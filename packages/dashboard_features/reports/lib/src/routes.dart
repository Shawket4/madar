/// The reports area's pages: six reports on one frame (the web's
/// `features/reports`), Ask Basira, and the old report addresses, each on the
/// tab that replaced it.
///
/// A report's rights, modules and plan features are per TAB, in `tabs.dart`:
/// the page itself says when none is the person's, or what the shop lacks.
library;

import 'package:dashboard_core/dashboard_core.dart';

import 'basira/basira_page.dart';
import 'legal/legal_report_page.dart';
import 'old_addresses.dart';
import 'people/people_report_page.dart';
import 'profit/profit_report_page.dart';
import 'sales/sales_report_page.dart';
import 'stock/stock_report_page.dart';
import 'tills/tills_report_page.dart';

const List<DashRoute> reportsRoutes = [
  DashRoute(
    path: '/reports/sales',
    builder: salesReportPageBuilder,
    titleKey: 'reports.titles.sales',
    titleFallback: 'Sales',
    prefetch: prefetchSalesReport,
    rememberQuery: ['tab', 'gran', 'kind'],
  ),
  DashRoute(
    path: '/reports/profit',
    builder: profitReportPageBuilder,
    titleKey: 'reports.titles.profit',
    titleFallback: 'Profit',
    prefetch: prefetchProfitReport,
    rememberQuery: ['tab', 'basis', 'view', 'cls', 'flagged'],
  ),
  DashRoute(
    path: '/reports/tills',
    builder: tillsReportPageBuilder,
    titleKey: 'reports.titles.tills',
    titleFallback: 'Tills',
    prefetch: prefetchTillsReport,
    rememberQuery: ['tab', 'all', 'gran', 'type', 'teller', 'item', 'q'],
    // A teller or an item belongs to the branch it was picked in.
    branchQuery: ['teller', 'item'],
  ),
  DashRoute(
    path: '/reports/stock',
    builder: stockReportPageBuilder,
    titleKey: 'reports.titles.stock',
    titleFallback: 'Stock & purchasing',
    prefetch: prefetchStockReport,
    rememberQuery: ['tab', 'supplier'],
  ),
  DashRoute(
    path: '/reports/people',
    builder: peopleReportPageBuilder,
    titleKey: 'reports.titles.people',
    titleFallback: 'People',
    prefetch: prefetchPeopleReport,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/reports/legal',
    builder: legalReportPageBuilder,
    titleKey: 'reports.titles.legal',
    titleFallback: 'Tax & audit',
    prefetch: prefetchLegalReport,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/basira',
    builder: basiraPageBuilder,
    titleKey: 'basira.title',
    titleFallback: 'Basira',
    module: OrgModule.pos,
  ),
  // ── the old addresses (old_addresses.dart) ──
  DashRoute(path: '/reports/operations', redirect: oldReportRedirect),
  DashRoute(path: '/reports/financial', redirect: oldReportRedirect),
  DashRoute(path: '/reports/inventory', redirect: oldReportRedirect),
  DashRoute(path: '/reports/purchasing', redirect: oldReportRedirect),
  DashRoute(path: '/reports/bundles', redirect: oldReportRedirect),
  DashRoute(path: '/reports/order-flow', redirect: oldReportRedirect),
  DashRoute(path: '/reports/payouts', redirect: oldReportRedirect),
  DashRoute(path: '/reports/staff-pool', redirect: oldReportRedirect),
  DashRoute(path: '/reports/staff', redirect: oldReportRedirect),
  DashRoute(path: '/staff/reports', redirect: oldReportRedirect),
  DashRoute(path: '/reports/loyalty', redirect: oldReportRedirect),
  DashRoute(path: '/reports/operations/tables', redirect: oldReportRedirect),
  DashRoute(
    path: '/reports/operations/profitability',
    redirect: oldReportRedirect,
  ),
  DashRoute(path: '/insights/profitability', redirect: oldReportRedirect),
  DashRoute(path: '/insights/tables', redirect: oldReportRedirect),
  DashRoute(path: '/insights/sales', redirect: oldReportRedirect),
  DashRoute(path: '/insights/inventory-reports', redirect: oldReportRedirect),
  DashRoute(path: '/inventory/reports', redirect: oldReportRedirect),
  DashRoute(path: '/analytics', redirect: oldReportRedirect),
];
