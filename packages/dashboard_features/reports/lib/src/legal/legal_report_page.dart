/// Reports › Tax & audit: the VAT summary, plus a trail of every kind of money
/// or record a person corrected after the fact (the web's
/// `features/reports/legal`). Every audit is the same report shape from the
/// server: a total, a breakdown by reason and one by who did it.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/report_page.dart';
import '../tabs.dart';
import 'audit_tab.dart';
import 'legal_providers.dart';
import 'legal_words.dart';
import 'tax_tab.dart';

/// The route's page.
Widget legalReportPageBuilder(BuildContext context, GoRouterState state) =>
    ReportPage(
      report: Report.legal,
      uri: state.uri,
      onTabIntent: (ref, tab) {
        final q = legalQueryOf(ref.read(currentScopeProvider));
        if (q != null) ref.warm(_read(tab, q));
      },
      body: (context, tab, query) => _LegalTab(tab: tab),
    );

FutureProvider<Object?> _read(String tab, LegalQuery q) => tab == 'tax'
    ? legalTaxProvider(q)
    : legalAuditProvider((LegalTab.byId(tab), q));

/// The first tab this person sees.
void prefetchLegalReport(DashPrefetcher warm, Scope s) {
  final open = openReportTab(
    null,
    Report.legal.visible(warm.read(reportAccessProvider)),
  );
  final q = legalQueryOf(s);
  if (open != null && q != null) warm(_read(open.id, q));
}

class _LegalTab extends ConsumerWidget {
  const _LegalTab({required this.tab});

  final String tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = legalQueryOf(ref.watch(currentScopeProvider));
    // A platform admin who has not picked a business.
    if (q == null) return const DashSkeleton(height: 112);
    return tab == 'tax'
        ? LegalTaxTab(query: q)
        : LegalAuditTab(tab: LegalTab.byId(tab), query: q);
  }
}
