/// Old report addresses: each lands on its own tab with whatever else the link
/// carried (a filter), as the web's `features/reports/redirects.ts`. The
/// branch and the dates are the top bar's in this app, so they stay as they
/// are.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'tabs.dart';

/// Where an old tab went: a report's tab, or a page.
class _To {
  const _To(this.report, this.tab) : path = null;
  const _To.page(String this.path) : report = null, tab = null;

  final Report? report;
  final String? tab;
  final String? path;
}

/// Old address -> where each of its tabs went; `''` is the tab it opened on.
const Map<String, Map<String, _To>> _old = {
  '/reports/operations': {
    '': _To(Report.sales, 'overview'),
    'items': _To(Report.sales, 'items'),
    'branches': _To(Report.sales, 'branches'),
    'tables': _To(Report.sales, 'tables'),
    'tellers': _To(Report.people, 'tellers'),
    'waiters': _To(Report.people, 'waiters'),
  },
  '/reports/financial': {
    '': _To(Report.profit, 'profitability'),
    'repricing': _To(Report.profit, 'repricing'),
    'decisions': _To(Report.profit, 'decisions'),
    'valuation': _To(Report.profit, 'valuation'),
    'revenue': _To(Report.sales, 'revenue'),
    'channel': _To(Report.sales, 'channels'),
    'supplierSpend': _To(Report.stock, 'purchases'),
    'materialCostTrend': _To(Report.stock, 'prices'),
  },
  '/reports/inventory': {
    '': _To(Report.stock, 'consumption'),
    'shrinkage': _To(Report.stock, 'shrinkage'),
    'waste': _To(Report.stock, 'waste'),
    'poLeadTime': _To(Report.stock, 'suppliers'),
    // A live list, not a period's: Today has it, with the reorder button.
    'lowStock': _To.page('/inventory/today'),
  },
  '/reports/purchasing': {
    '': _To(Report.stock, 'purchases'),
    'openPos': _To(Report.stock, 'openOrders'),
    'performance': _To(Report.stock, 'suppliers'),
    'ppv': _To(Report.stock, 'differences'),
    'matchExceptions': _To(Report.stock, 'exceptions'),
    'inputVat': _To(Report.stock, 'inputVat'),
  },
  '/reports/bundles': {'': _To(Report.sales, 'combos')},
  '/reports/order-flow': {'': _To(Report.sales, 'speed')},
  '/reports/payouts': {'': _To(Report.tills, 'payouts')},
  '/reports/staff-pool': {'': _To(Report.stock, 'staffDrinks')},
  '/reports/staff': {'': _To(Report.people, 'attendance')},
  '/staff/reports': {
    '': _To(Report.people, 'attendance'),
    'labour': _To(Report.people, 'labour'),
    'payroll': _To(Report.people, 'payroll'),
    'advances': _To(Report.people, 'advances'),
  },
  '/reports/loyalty': {'': _To.page('/rewards')},
  '/reports/operations/tables': {'': _To(Report.sales, 'tables')},
  '/reports/operations/profitability': {
    '': _To(Report.profit, 'profitability'),
  },
  '/insights/profitability': {'': _To(Report.profit, 'profitability')},
  '/insights/tables': {'': _To(Report.sales, 'tables')},
  '/insights/sales': {'': _To(Report.sales, 'overview')},
  '/insights/inventory-reports': {'': _To(Report.stock, 'consumption')},
  '/inventory/reports': {'': _To(Report.stock, 'consumption')},
  '/analytics': {'': _To(Report.sales, 'overview')},
};

Iterable<String> get oldReportAddresses => _old.keys;

/// The scope's own keys: a link's branch and dates mean nothing here.
const _scopeKeys = {'preset', 'from', 'to', 'branch', 'org', 'scope'};

/// The new address of [path] with [query]; null when it is no old report.
String? oldReportTarget(String path, [Map<String, String> query = const {}]) {
  final tabs = _old[path];
  if (tabs == null) return null;
  var to = tabs[query['tab']] ?? tabs['']!;
  // Repricing and Decisions were tabs inside Menu profitability.
  final inner = query['ptab'];
  if (to.tab == 'profitability' &&
      (inner == 'repricing' || inner == 'decisions')) {
    to = _To(Report.profit, inner);
  }
  final kept = {
    for (final e in query.entries)
      if (e.key != 'tab' &&
          e.key != 'ptab' &&
          e.key != 'inv' &&
          !_scopeKeys.contains(e.key))
        e.key: e.value,
    'tab': ?to.tab,
  };
  return Uri(
    path: to.path ?? to.report!.path,
    queryParameters: kept.isEmpty ? null : kept,
  ).toString();
}

/// The redirect of an old address's route.
String? oldReportRedirect(BuildContext context, GoRouterState state) =>
    oldReportTarget(state.uri.path, state.uri.queryParameters);
