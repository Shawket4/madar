/// Reports › Tills: the record of every drawer: what it took, when it ran,
/// and what was paid out of it (the web's `features/reports/tills`).
///
/// Offered to holders of `till.read.branch` only: the route answers plain
/// `till.read` with the caller's OWN drawers, which under this title would
/// read as the branch's.
library;

import 'package:dashboard_api/dashboard_api.dart' show TillSessionRow;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/report_page.dart';
import '../payouts/payouts_providers.dart';
import '../payouts/payouts_tab.dart';
import '../shared/report_rules.dart';
import '../tabs.dart';
import 'sales_tab.dart';
import 'sessions_tab.dart';
import 'tills_lib.dart';
import 'tills_parts.dart';
import 'tills_reads.dart';
import 'timing_tab.dart';

/// The route's page.
Widget tillsReportPageBuilder(BuildContext context, GoRouterState state) =>
    ReportPage(
      report: Report.tills,
      uri: state.uri,
      onTabIntent: (ref, tab) {
        final s = ref.read(currentScopeProvider);
        if (tab == 'payouts') {
          ref
            ..warm(payoutsReportProvider(payoutsKey(s)))
            ..warm(payoutRowsProvider(payoutRowsKey(s)));
        } else {
          ref.warm(tillSessionsProvider(tillSessionsKey(s)));
        }
      },
      body: (context, tab, query) => tab == 'payouts'
          ? PayoutsTab(query: query)
          : _SessionTabs(tab: tab, query: query),
    );

/// The sessions, for whoever may open the report.
void prefetchTillsReport(DashPrefetcher warm, Scope s) {
  if (Report.tills.visible(warm.read(reportAccessProvider)).isEmpty) return;
  warm(tillSessionsProvider(tillSessionsKey(s)));
}

/// Three tabs over the one list. "All branches" is the branches the person
/// works at, resolved server-side.
class _SessionTabs extends ConsumerWidget {
  const _SessionTabs({required this.tab, required this.query});

  final String tab;
  final ReportQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final key = tillSessionsKey(ref.watch(currentScopeProvider));
    final q = ref.watch(tillSessionsProvider(key));
    final error = q.failed ? q.error : null;
    // A refused range (400: over 5000 sessions) is the person's to fix, by
    // shortening the period: say that, and do not offer a Retry that cannot
    // work.
    final refused = isRangeRefused(error);
    final load = TillRows(
      rows: q.value ?? const <TillSessionRow>[],
      loading: q.awaitingFirst,
      error: refused ? t('reports.tills.rangeRefused') : error,
      onRetry: refused
          ? null
          : () => ref.invalidate(tillSessionsProvider(key)),
      retrying: error != null && q.isLoading,
    );
    return switch (tab) {
      'sales' => TillSalesTab(
        load: load,
        showAll: query['all'] == 'true',
        onShowAll: (all) => query.set(context, {'all': all ? 'true' : null}),
      ),
      'timing' => TillTimingTab(load: load),
      _ => TillSessionsTab(load: load),
    };
  }
}
