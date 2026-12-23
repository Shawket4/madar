/// The accounting area's pages (`/accounting/journal`, `/accounting/ledger`,
/// `/accounting/statements`, `/accounting/accounts`) with the caps of the nav
/// and the `accounting` module; `/accounting` goes to the journal.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'accounts/accounts_page.dart';
import 'journal/journal_page.dart';
import 'accounts/accounts_data.dart' show accountsListProvider;
import 'ledger/ledger_page.dart';
import 'shared/accounting_data.dart';
import 'shared/page_parts.dart' show scopeDaysProvider;
import 'statements/statements_page.dart';

Widget _journal(BuildContext c, GoRouterState s) => const JournalPage();
Widget _ledger(BuildContext c, GoRouterState s) => const LedgerPage();
Widget _statements(BuildContext c, GoRouterState s) => const StatementsPage();
Widget _accounts(BuildContext c, GoRouterState s) => const AccountsPage();

const List<DashRoute> accountingRoutes = [
  DashRoute(
    path: '/accounting',
    redirect: _toJournal,
    module: OrgModule.accounting,
    caps: [Cap.accountingRead],
  ),
  DashRoute(
    path: '/accounting/journal',
    rememberQuery: ['tab', 'source', 'kind', 'status', 'q', 'page'],
    builder: _journal,
    titleKey: 'nav.accJournal',
    titleFallback: 'Journal',
    caps: [Cap.accountingRead],
    module: OrgModule.accounting,
    prefetch: _prefetchJournal,
  ),
  DashRoute(
    path: '/accounting/ledger',
    rememberQuery: ['account'],
    builder: _ledger,
    titleKey: 'nav.accLedger',
    titleFallback: 'General ledger',
    caps: [Cap.accountingReportsRead],
    module: OrgModule.accounting,
    prefetch: _prefetchAccounts,
  ),
  DashRoute(
    path: '/accounting/statements',
    rememberQuery: ['tab', 'compare', 'cfrom', 'cto', 'byBranch'],
    builder: _statements,
    titleKey: 'nav.accStatements',
    titleFallback: 'Financial statements',
    caps: [Cap.accountingReportsRead],
    module: OrgModule.accounting,
    prefetch: _prefetchStatements,
  ),
  DashRoute(
    path: '/accounting/accounts',
    rememberQuery: ['show', 'q'],
    builder: _accounts,
    titleKey: 'nav.accAccounts',
    titleFallback: 'Chart of accounts',
    caps: [Cap.accountingRead],
    module: OrgModule.accounting,
    prefetch: _prefetchChart,
  ),
];

String? _toJournal(BuildContext context, GoRouterState state) =>
    '/accounting/journal';

/// Every page starts with the org's accounting settings (set up or not).
void _prefetchSettings(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId != null) warm(accountingSettingsProvider(orgId));
}

/// The settings and the chart.
void _prefetchAccounts(DashPrefetcher warm, Scope s) {
  _prefetchSettings(warm, s);
  final orgId = s.orgId;
  if (orgId != null) warm(accountsProvider(orgId));
}

/// The settings and the journal's first page.
void _prefetchJournal(DashPrefetcher warm, Scope s) {
  _prefetchSettings(warm, s);
  final orgId = s.orgId;
  if (orgId == null) return;
  final days = warm.read(scopeDaysProvider);
  final size = warm.read(pageSizeProvider);
  warm(
    journalEntriesProvider((
      orgId: orgId,
      from: days.from,
      to: days.to,
      sourceType: null,
      kind: null,
      status: null,
      branchId: s.branchId,
      q: null,
      limit: size,
      offset: 0,
    )),
  );
}

/// The settings and the trial balance.
void _prefetchStatements(DashPrefetcher warm, Scope s) {
  _prefetchSettings(warm, s);
  final orgId = s.orgId;
  if (orgId == null) return;
  final days = warm.read(scopeDaysProvider);
  warm(
    trialBalanceProvider((
      orgId: orgId,
      from: days.from,
      to: days.to,
      branchId: s.branchId,
    )),
  );
}

/// The settings and the chart the page lists (archived ones hidden).
void _prefetchChart(DashPrefetcher warm, Scope s) {
  _prefetchAccounts(warm, s);
  final orgId = s.orgId;
  if (orgId == null) return;
  warm(accountsListProvider((orgId: orgId, archived: false)));
}
