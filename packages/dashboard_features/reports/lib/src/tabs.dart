/// Every report, its tabs in order, and what each tab needs (the web's
/// `features/reports/tabs.ts`). The ONE list the pages, the sidebar's
/// prefetch and the old addresses read. A tab keeps the right, module and
/// plan feature of the report it came from; a report opens for whoever sees
/// one of its tabs.
library;

import 'package:dashboard_core/dashboard_core.dart';

/// What decides which tabs show.
typedef ReportAccess = ({
  bool Function(String cap) can,
  bool Function(String cap) canEverywhere,
  List<String> modules,

  /// The plan's features; null = not known, which reads as Paid.
  Set<String>? features,
});

class ReportTab {
  const ReportTab(
    this.id,
    this.labelKey,
    this.fallback, {
    this.caps = const [],
    this.everywhere = false,
    this.modules = const [],
    this.anyModule = const [],
    this.feature,
    this.branch = true,
    this.dates = true,
  });

  final String id;
  final String labelKey;
  final String fallback;

  /// Every one of these.
  final List<String> caps;

  /// The report is the whole business's: held at one branch only, the server
  /// refuses it.
  final bool everywhere;

  /// Every one of these modules switched on.
  final List<String> modules;

  /// And at least one of these (empty = no such rule).
  final List<String> anyModule;
  final String? feature;

  /// What the tab reads from the top bar.
  final bool branch;
  final bool dates;

  bool opensFor(ReportAccess a) =>
      closedTo(a.modules, a.features) == null &&
      caps.every(everywhere ? a.canEverywhere : a.can);

  /// What this SHOP lacks for the tab, the module first; null when it is open
  /// to the shop.
  ReportClosure? closedTo(List<String> on, Set<String>? features) {
    for (final m in modules) {
      if (!on.contains(m)) return ReportClosure.module(m);
    }
    if (anyModule.isNotEmpty && !anyModule.any(on.contains)) {
      return ReportClosure.module(anyModule.first);
    }
    final f = feature;
    return f != null && features != null && !features.contains(f)
        ? ReportClosure.feature(f)
        : null;
  }
}

/// Why a report is closed to a whole shop: a module switched off, or a
/// feature its plan lacks. Nobody's right, so it never says to ask the owner.
class ReportClosure {
  const ReportClosure.module(String this.module) : feature = null;
  const ReportClosure.feature(String this.feature) : module = null;

  final String? module;
  final String? feature;

  @override
  bool operator ==(Object other) =>
      other is ReportClosure &&
      other.module == module &&
      other.feature == feature;

  @override
  int get hashCode => Object.hash(module, feature);

  @override
  String toString() => 'ReportClosure(${module ?? feature})';
}

const _pos = [OrgModule.pos];
const _dawam = [OrgModule.dawam];
const _payables = [OrgModule.payables];

/// What was ordered and received: a shop with Payables but no till (a
/// factory) reads it too.
const _posOrPayables = [OrgModule.pos, OrgModule.payables];

enum Report {
  sales('reports.titles.sales', 'Sales', [
    ReportTab(
      'overview',
      'reports.tabs.overview',
      'Overview',
      caps: [Cap.ordersRead],
      modules: _pos,
    ),
    ReportTab(
      'revenue',
      'reports.tabs.revenue',
      'Over time',
      caps: [Cap.ordersRead],
      modules: _pos,
    ),
    ReportTab(
      'channels',
      'reports.tabs.channels',
      'Channels',
      caps: [Cap.ordersRead],
      modules: _pos,
    ),
    ReportTab(
      'items',
      'reports.tabs.items',
      'Items',
      caps: [Cap.ordersRead],
      modules: _pos,
    ),
    ReportTab(
      'combos',
      'reports.tabs.combos',
      'Combos & deals',
      caps: [Cap.reportsBundles],
      modules: _pos,
    ),
    ReportTab(
      'branches',
      'reports.tabs.branches',
      'Branches',
      caps: [Cap.ordersRead],
      modules: _pos,
      branch: false,
    ),
    // Orders to open the report, and reports.read: the server refuses its
    // figures without it.
    ReportTab(
      'tables',
      'reports.tabs.tables',
      'Tables',
      caps: [Cap.ordersRead, Cap.reportsRead],
      modules: _pos,
      feature: 'floor',
    ),
    ReportTab(
      'speed',
      'reports.tabs.speed',
      'Order speed',
      caps: [Cap.reportsRead],
      modules: _pos,
    ),
  ]),
  profit('reports.titles.profit', 'Profit', [
    // Profit per item is made from what each item costs: the server asks for
    // "See recipes and costs" too.
    ReportTab(
      'profitability',
      'reports.tabs.profitability',
      'Menu profitability',
      caps: [Cap.ordersRead, Cap.recipesRead],
      modules: _pos,
    ),
    // Today's figures: a period would change nothing.
    ReportTab(
      'repricing',
      'reports.tabs.repricing',
      'Repricing',
      caps: [Cap.ordersRead, Cap.recipesRead],
      modules: _pos,
      dates: false,
    ),
    ReportTab(
      'decisions',
      'reports.tabs.decisions',
      'Decisions',
      caps: [Cap.ordersRead, Cap.recipesRead],
      modules: _pos,
      dates: false,
    ),
    ReportTab(
      'valuation',
      'reports.tabs.valuation',
      'Stock value',
      caps: [Cap.inventoryRead],
      modules: _pos,
      dates: false,
    ),
  ]),
  // Every drawer at the branch: till.read.branch. The routes answer plain
  // till.read too, but only with the caller's own sessions.
  tills('reports.titles.tills', 'Tills', [
    ReportTab(
      'sessions',
      'reports.tabs.sessions',
      'Sessions',
      caps: [Cap.tillReadBranch],
      modules: _pos,
    ),
    ReportTab(
      'sales',
      'reports.tabs.tillSales',
      'Sales by till',
      caps: [Cap.tillReadBranch],
      modules: _pos,
    ),
    ReportTab(
      'timing',
      'reports.tabs.timing',
      'Open & close',
      caps: [Cap.tillReadBranch],
      modules: _pos,
    ),
    ReportTab(
      'payouts',
      'reports.tabs.payouts',
      'Pay-outs',
      caps: [Cap.tillReadBranch],
      modules: _pos,
    ),
  ]),
  stock('reports.titles.stock', 'Stock & purchasing', [
    ReportTab(
      'consumption',
      'reports.tabs.consumption',
      'Consumption',
      caps: [Cap.inventoryRead],
      modules: _pos,
      feature: 'inventory',
    ),
    ReportTab(
      'shrinkage',
      'reports.tabs.shrinkage',
      'Shrinkage',
      caps: [Cap.inventoryRead],
      modules: _pos,
      feature: 'inventory',
    ),
    ReportTab(
      'waste',
      'reports.tabs.waste',
      'Waste',
      caps: [Cap.inventoryRead],
      modules: _pos,
      feature: 'inventory',
    ),
    // Without the payables module these two show the older, shorter figures
    // (stock/stock_reads.dart).
    ReportTab(
      'purchases',
      'reports.tabs.purchases',
      'Purchases',
      caps: [Cap.purchasingOrdersRead],
      anyModule: _posOrPayables,
    ),
    ReportTab(
      'suppliers',
      'reports.tabs.suppliers',
      'Supplier performance',
      caps: [Cap.purchasingOrdersRead],
      anyModule: _posOrPayables,
      feature: 'inventory',
    ),
    ReportTab(
      'prices',
      'reports.tabs.prices',
      'Price changes',
      caps: [Cap.purchasingOrdersRead],
      modules: _pos,
    ),
    ReportTab(
      'openOrders',
      'reports.tabs.openOrders',
      'Open orders',
      caps: [Cap.purchasingOrdersRead],
      anyModule: _posOrPayables,
      feature: 'inventory',
      dates: false,
    ),
    ReportTab(
      'differences',
      'reports.tabs.differences',
      'Order and bill prices',
      caps: [Cap.purchasingBillsRead],
      modules: _payables,
      feature: 'inventory',
    ),
    ReportTab(
      'exceptions',
      'reports.tabs.exceptions',
      'Match exceptions',
      caps: [Cap.purchasingBillsRead],
      modules: _payables,
      feature: 'inventory',
    ),
    ReportTab(
      'inputVat',
      'reports.tabs.inputVat',
      'Input VAT',
      caps: [Cap.purchasingBillsRead],
      modules: _payables,
      feature: 'inventory',
    ),
    // Whoever may record a staff drink sees what the branch has given.
    ReportTab(
      'staffDrinks',
      'reports.tabs.staffDrinks',
      'Staff drinks',
      caps: [Cap.ordersStaffDrinkRecord],
      modules: _pos,
    ),
  ]),
  people('reports.titles.people', 'People', [
    ReportTab(
      'tellers',
      'reports.tabs.tellers',
      'Tellers',
      caps: [Cap.ordersRead],
      modules: _pos,
    ),
    ReportTab(
      'waiters',
      'reports.tabs.waiters',
      'Waiters',
      caps: [Cap.ordersRead],
      modules: _pos,
    ),
    // The metrics query's figures: the server refuses them without
    // reports.read too.
    ReportTab(
      'riders',
      'reports.tabs.riders',
      'Riders',
      caps: [Cap.ordersRead, Cap.reportsRead],
      modules: _pos,
      feature: 'online',
    ),
    ReportTab(
      'attendance',
      'reports.tabs.attendance',
      'Attendance',
      caps: [Cap.hrAttendanceRead],
      modules: _dawam,
      feature: 'dawam',
    ),
    // There are no sales to compare with when the till is off (DSH-4).
    ReportTab(
      'labour',
      'reports.tabs.labour',
      'Labour vs sales',
      caps: [Cap.hrPayrollRead],
      modules: [OrgModule.dawam, OrgModule.pos],
      feature: 'dawam',
    ),
    ReportTab(
      'payroll',
      'reports.tabs.payroll',
      'Payroll',
      caps: [Cap.hrPayrollRead],
      everywhere: true,
      modules: _dawam,
      feature: 'dawam',
    ),
    ReportTab(
      'advances',
      'reports.tabs.advances',
      'Advances',
      caps: [Cap.hrPayrollRead],
      modules: _dawam,
      feature: 'dawam',
    ),
  ]),
  legal('reports.titles.legal', 'Tax & audit', [
    ReportTab(
      'tax',
      'reports.legal.tabs.tax',
      'Tax',
      caps: [Cap.reportsLegal],
      modules: _pos,
    ),
    ReportTab(
      'refunds',
      'reports.legal.tabs.refunds',
      'Refunds',
      caps: [Cap.reportsLegal],
      modules: _pos,
    ),
    ReportTab(
      'voids',
      'reports.legal.tabs.voids',
      'Voids',
      caps: [Cap.reportsLegal],
      modules: _pos,
    ),
    ReportTab(
      'discounts',
      'reports.legal.tabs.discounts',
      'Discounts',
      caps: [Cap.reportsLegal],
      modules: _pos,
    ),
    ReportTab(
      'waivers',
      'reports.legal.tabs.waivers',
      'Waivers',
      caps: [Cap.reportsLegal],
      modules: _pos,
    ),
    ReportTab(
      'price_overrides',
      'reports.legal.tabs.priceOverrides',
      'Price overrides',
      caps: [Cap.reportsLegal],
      modules: _pos,
    ),
    // Pay and attendance are checked separately by the server (payroll is
    // owner-only by default).
    ReportTab(
      'manual_deductions',
      'reports.legal.tabs.manualDeductions',
      'Manual deductions',
      caps: [Cap.reportsLegal, Cap.hrPayrollRead],
      modules: _dawam,
    ),
    ReportTab(
      'deduction_overrides',
      'reports.legal.tabs.deductionOverrides',
      'Deduction overrides',
      caps: [Cap.reportsLegal, Cap.hrPayrollRead],
      modules: _dawam,
    ),
    ReportTab(
      'loyalty_adjustments',
      'reports.legal.tabs.loyaltyAdjustments',
      'Loyalty adjustments',
      caps: [Cap.reportsLegal],
      modules: _pos,
    ),
    ReportTab(
      'attendance_corrections',
      'reports.legal.tabs.attendanceCorrections',
      'Attendance corrections',
      caps: [Cap.reportsLegal, Cap.hrAttendanceRead],
      modules: _dawam,
    ),
  ]);

  const Report(this.titleKey, this.title, this.tabs);

  final String titleKey;
  final String title;

  /// Every tab, in order.
  final List<ReportTab> tabs;

  String get path => '/reports/$name';

  ReportTab? tab(String? id) {
    for (final t in tabs) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// The tabs this person sees in this shop, in order.
  List<ReportTab> visible(ReportAccess a) => [
    for (final t in tabs)
      if (t.opensFor(a)) t,
  ];

  /// Why the report shows nothing for the tab a link [asked] for, when it is
  /// the shop's plan and not the person's rights: that tab's own reason, or,
  /// with no tab in the link, the first tab's while the shop has none.
  ReportClosure? closure(
    String? asked,
    List<String> modules,
    Set<String>? features,
  ) {
    ReportClosure? why(ReportTab t) => t.closedTo(modules, features);
    final named = tab(asked);
    if (named != null) return why(named);
    return tabs.every((t) => why(t) != null) ? why(tabs.first) : null;
  }
}

/// The tab a page opens on: the one asked for when the person sees it, else
/// their first.
ReportTab? openReportTab(String? picked, List<ReportTab> visible) {
  for (final t in visible) {
    if (t.id == picked) return t;
  }
  return visible.isEmpty ? null : visible.first;
}
