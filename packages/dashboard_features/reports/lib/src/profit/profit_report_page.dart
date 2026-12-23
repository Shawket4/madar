/// Reports › Profit: what each item puts in the till, what to reprice, and
/// what the stock is worth (the web's `features/reports/profit`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/report_page.dart';
import '../tabs.dart';
import 'insight_tabs.dart';
import 'profit_reads.dart';
import 'profitability_tab.dart';
import 'valuation_tab.dart';

/// The route's page.
Widget profitReportPageBuilder(BuildContext context, GoRouterState state) =>
    ReportPage(
      report: Report.profit,
      uri: state.uri,
      onTabIntent: _warmTab,
      body: (context, tab, query) => _ProfitTab(tab: tab, query: query),
    );

class _ProfitTab extends ConsumerWidget {
  const _ProfitTab({required this.tab, required this.query});

  final String tab;
  final ReportQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ref.watch(currentScopeProvider);
    final org = scope.orgId;
    if (org == null) {
      return DashEmptyState(
        icon: 'building-2',
        title: ref.watch(tProvider)('insights.pickOrg'),
      );
    }
    return switch (tab) {
      'profitability' => ProfitabilityTab(query: query),
      'repricing' => FinRepricingTab(branchId: scope.scopeBranchId),
      'decisions' => FinDecisionsTab(orgId: org, branchId: scope.branchId),
      _ => const ValuationTab(),
    };
  }
}

/// The ledger's read, for whoever sees it: the tab a bare link opens.
void prefetchProfitReport(DashPrefetcher warm, Scope s) {
  final open = openReportTab(
    null,
    Report.profit.visible(warm.read(reportAccessProvider)),
  );
  if (s.orgId != null && open?.id == 'profitability') {
    warm(finLedgerProvider(s.finLedger()));
  }
}

void _warmTab(WidgetRef ref, String tab) {
  final s = ref.read(currentScopeProvider);
  final org = s.orgId;
  if (org == null) return;
  switch (tab) {
    case 'profitability':
      ref.warm(finLedgerProvider(s.finLedger()));
    case 'repricing':
      ref.warm(finRepricingProvider(s.scopeBranchId));
    case 'decisions':
      ref
        ..warm(finDecisionsProvider((orgId: org, branchId: s.branchId)))
        ..warm(finUsersProvider(org));
    default:
      ref.warm(finCatalogProvider(org));
      if (s.branchId case final branch?) {
        ref.warm(finBranchValuationProvider(branch));
      } else {
        ref.warm(finOrgValuationProvider(org));
      }
  }
}
