/// Reports › Sales: what sold, when, how, where, and how fast it was handed
/// over (the web's `features/reports/sales`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../frame/report_page.dart';
import '../tabs.dart';
import 'branches_tab.dart';
import 'channels_tab.dart';
import 'combos_reads.dart';
import 'combos_tab.dart';
import 'items_tab.dart';
import 'over_time_tab.dart';
import 'overview_tab.dart';
import 'sales_reads.dart';
import 'speed_reads.dart';
import 'speed_tab.dart';
import 'tables_tab.dart';

/// The route's page.
Widget salesReportPageBuilder(
  BuildContext context,
  GoRouterState state,
) => ReportPage(
  report: Report.sales,
  uri: state.uri,
  onTabIntent: _warmTab,
  body: (context, tab, query) => switch (tab) {
    'overview' => const SalesOverviewTab(),
    'revenue' => SalesOverTimeTab(
      gran: query.oneOf('gran', salesGranularities) ?? defaultSalesGranularity,
      onGran: (g) =>
          query.set(context, {'gran': g == defaultSalesGranularity ? null : g}),
    ),
    'channels' => const SalesChannelsTab(),
    'items' => const SalesItemsTab(),
    'combos' => SalesCombosTab(
      kind: query['kind'] == BundleKind.deal.name
          ? BundleKind.deal
          : BundleKind.combo,
      onKind: (k) =>
          query.set(context, {'kind': k == BundleKind.combo ? null : k.name}),
    ),
    'branches' => const SalesBranchesTab(),
    'tables' => const SalesTablesTab(),
    _ => const SalesSpeedTab(),
  },
);

/// The Overview's read, for whoever sees it: the tab a bare link opens.
void prefetchSalesReport(DashPrefetcher warm, Scope s) {
  if (openReportTab(
        null,
        Report.sales.visible(warm.read(reportAccessProvider)),
      )?.id !=
      'overview') {
    return;
  }
  if (warm.read(authzStateProvider).can(Cap.paymentMethodsRead)) {
    warm(shopPaymentMethodsProvider);
  }
  warm(
    opsSalesProvider(
      s.opsSales(excludeItemsParam(warm.read(excludedItemsProvider(s.orgId)))),
    ),
  );
}

/// Intent: warms what [tab] reads when it mounts.
void _warmTab(WidgetRef ref, String tab) {
  final s = ref.read(currentScopeProvider);
  final sales = s.opsSales(
    excludeItemsParam(ref.read(excludedItemsProvider(s.orgId))),
  );
  switch (tab) {
    case 'overview':
      ref.warm(opsSalesProvider(sales));
    case 'revenue':
      warmSalesOverTime(ref, defaultSalesGranularity);
    case 'channels':
      ref.warm(channelsProvider(s.opsRange));
    case 'items':
      ref
        ..warm(opsItemsProvider(s.opsRange))
        ..warm(opsAddonsProvider(s.opsRange))
        ..warm(opsSalesProvider(sales));
    case 'combos':
      ref.warm(
        bundlesReportProvider(
          bundlesQuery(ref.read(formatProvider), s, BundleKind.combo),
        ),
      );
    case 'branches':
      if (s.orgId != null) ref.warm(opsBranchesProvider(s.opsOrgRange));
    case 'tables':
      ref.warm(
        opsTablesProvider(
          s.opsTables(opsMetricsLocale(ref.read(localeProvider))),
        ),
      );
      if (s.branchId case final branch?) {
        ref.warm(opsFloorTablesProvider(branch));
      }
    case 'speed':
      ref.warm(flowSpeedProvider(flowSpeedKey(ref.read(formatProvider), s)));
  }
}
