/// The reports area's pages: six reports on one frame (the web's
/// `features/reports`) and Ask Basira. The old addresses are the shell's
/// (`legacyRedirects`), each on the tab that replaced it.
///
/// A report's rights, modules and plan features are per TAB, in `tabs.dart`:
/// the page itself says when none is the person's, or what the shop lacks.
library;

import 'package:dashboard_core/dashboard_core.dart';

import 'basira/basira_page.dart';
import 'legal/legal_report_page.dart';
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
    whoKey: 'reports.noAccess',
    prefetch: prefetchSalesReport,
    rememberQuery: ['tab', 'gran', 'kind'],
  ),
  DashRoute(
    path: '/reports/profit',
    builder: profitReportPageBuilder,
    titleKey: 'reports.titles.profit',
    titleFallback: 'Profit',
    whoKey: 'reports.noAccess',
    prefetch: prefetchProfitReport,
    rememberQuery: ['tab', 'basis', 'view', 'cls', 'flagged'],
  ),
  DashRoute(
    path: '/reports/tills',
    builder: tillsReportPageBuilder,
    titleKey: 'reports.titles.tills',
    titleFallback: 'Tills',
    whoKey: 'reports.noAccess',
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
    whoKey: 'reports.noAccess',
    prefetch: prefetchStockReport,
    rememberQuery: ['tab', 'supplier'],
  ),
  DashRoute(
    path: '/reports/people',
    builder: peopleReportPageBuilder,
    titleKey: 'reports.titles.people',
    titleFallback: 'People',
    whoKey: 'reports.noAccess',
    prefetch: prefetchPeopleReport,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/reports/legal',
    builder: legalReportPageBuilder,
    titleKey: 'reports.titles.legal',
    titleFallback: 'Tax & audit',
    whoKey: 'reports.noAccess',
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
];
