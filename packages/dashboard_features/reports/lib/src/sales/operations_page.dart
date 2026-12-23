/// `/reports/operations` Operations (REP-OPS rows, plus the area-wide
/// REP-ALL rows): tabs Tables (default), Overview, Items, Tellers, Waiters,
/// Branches (`features/reports/operations/operations-reports-page.tsx`).
///
/// The tabs are page state, not routes (REP-ALL-022): a link that names one
/// (`?tab=overview`) opens it, any other opens the last one used, else Tables. One page header (title, period and, on the four tabs
/// that put rows in a table, the export, REP-OPS-004) and one tab row for
/// every tab; each tab body is built from the Overview's parts
/// (`../frame/report_kit.dart`, the web's `report-kit.tsx`), so none brings a
/// header, filter row or card style of its own.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart' show Space;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../shared/report_shared.dart';
import 'items_tab.dart';
import 'sales_reads.dart';
import 'ops_export.dart';
import 'overview_tab.dart';
import 'tables_tab.dart';

/// The route's page (`DashRoute.builder`).
Widget operationsPageBuilder(BuildContext context, GoRouterState state) =>
    OperationsReportPage(tab: state.uri.queryParameters['tab']);

/// The web's `prefetchRoute('/reports/operations')`: with a branch picked,
/// the Overview's branch sales, with no exclusions (the web's key carries
/// none, so a person with excluded items reads again, REP-ALL-029), and the
/// default tab's (Tables) floor tables. Tables' metrics are a POST query,
/// left to the page as on the web.
void prefetchOperations(DashPrefetcher warm, Scope s) {
  final branchId = s.branchId;
  if (branchId == null) return;
  warm(opsSalesProvider(s.opsSales(null)));
  warm(opsFloorTablesProvider(branchId));
}

/// Intent: warms what [tab]'s view reads when it mounts (its watches).
void opsWarmTab(WidgetRef ref, String tab) {
  final s = ref.read(currentScopeProvider);
  switch (tab) {
    case 'overview':
      final ex = excludeItemsParam(ref.read(excludedItemsProvider(s.orgId)));
      ref.warm(opsSalesProvider(s.opsSales(ex)));
    case 'items':
      ref.warm(opsItemsProvider(s.opsRange));
      ref.warm(opsAddonsProvider(s.opsRange));
      // The ranked table's revenue and category (the Overview's read) and
      // its pictures.
      final ex = excludeItemsParam(ref.read(excludedItemsProvider(s.orgId)));
      ref.warm(opsSalesProvider(s.opsSales(ex)));
      if (s.orgId != null) ref.warm(opsMenuItemsProvider(s.orgId!));
    case 'tellers':
      ref.warm(opsTellersProvider(s.opsRange));
    case 'waiters':
      ref.warm(opsWaitersProvider(s.opsRange));
    case 'branches':
      if (s.orgId != null) ref.warm(opsBranchesProvider(s.opsOrgRange));
    default:
      final locale = opsMetricsLocale(ref.read(localeProvider));
      ref.warm(opsTablesProvider(s.opsTables(locale)));
      final branchId = s.branchId;
      if (branchId != null) ref.warm(opsFloorTablesProvider(branchId));
  }
}

/// The tab strip, in the web's order (REP-OPS-003). Tabs are page state,
/// not routes (REP-ALL-022); every tab shows to whoever sees the page.
const List<DashRouteTab> operationsTabs = [
  DashRouteTab(id: 'tables', labelKey: 'reports.operations.tabs.tables'),
  DashRouteTab(id: 'overview', labelKey: 'reports.operations.tabs.overview'),
  DashRouteTab(id: 'items', labelKey: 'reports.operations.tabs.items'),
  DashRouteTab(id: 'tellers', labelKey: 'reports.operations.tabs.tellers'),
  DashRouteTab(id: 'waiters', labelKey: 'reports.operations.tabs.waiters'),
  DashRouteTab(id: 'branches', labelKey: 'reports.operations.tabs.branches'),
];

class OperationsReportPage extends ConsumerStatefulWidget {
  const OperationsReportPage({this.tab, super.key});

  /// The tab the address names; null (or one that isn't there) leaves the
  /// last one used, Tables to begin with.
  final String? tab;

  @override
  ConsumerState<OperationsReportPage> createState() =>
      _OperationsReportPageState();
}

class _OperationsReportPageState extends ConsumerState<OperationsReportPage>
    with DashRememberedState {
  late String _tab;

  // The tab comes back with the page (`DashRememberedState`).
  @override
  String get memoryKey => 'reports.operations';

  @override
  Map<String, Object?> get rememberedValues => {'tab': _tab};

  @override
  void restoreRemembered(DashMemo m) {
    _tab = _known(m.string('tab')) ?? 'tables';
  }

  String? _known(String? tab) =>
      operationsTabs.any((t) => t.id == tab) ? tab : null;

  @override
  void initState() {
    super.initState();
    final named = _known(widget.tab);
    if (named == null) return;
    _tab = named;
    rememberNow();
  }

  @override
  void didUpdateWidget(OperationsReportPage old) {
    super.didUpdateWidget(old);
    final named = _known(widget.tab);
    if (named == null || widget.tab == old.tab) return;
    _tab = named;
    rememberNow();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final authz = ref.watch(authzProvider);
    final title = t('reports.operations.title');
    if (!authz.ready) {
      // As the shell's gate (divergence SH-10): nothing while the person's
      // rights load, an error with Retry if they could not be read.
      final error = authz.error;
      if (error == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: DashErrorState(
          title: t('shell.accessLoadError'),
          message: errorMessage(error, t),
          retryLabel: t('common.retry'),
          onRetry: () => ref.read(authzProvider.notifier).refresh(),
        ),
      );
    }
    // REP-OPS-001 / REP-ALL-005.
    if (!authz.can(Cap.ordersRead)) {
      return Restricted(title: title, who: t('reports.noAccess'));
    }
    final body = switch (_tab) {
      'overview' => const OpsOverviewView(),
      'items' => const OpsItemsView(),
      'tellers' => const OpsTellersView(),
      'waiters' => const OpsWaitersView(),
      'branches' => const OpsBranchesView(),
      _ => const OpsTablesView(),
    };
    return DashPageScaffold(
      title: title,
      subtitleWidget: const ReportPeriodSubtitle(),
      actions: [
        if (opsExportTabs.contains(_tab))
          OpsExportButton(key: ValueKey('ops-export-$_tab'), tab: _tab),
      ],
      tabs: DashPageTabs<String>(
        value: _tab,
        onChanged: (v) => setState(() => _tab = v),
        onIntent: (v) => opsWarmTab(ref, v),
        tabs: [
          for (final tab in operationsTabs)
            DashTab(value: tab.id, label: t(tab.labelKey)),
        ],
      ),
      body: KeyedSubtree(key: ValueKey('ops-tab-$_tab'), child: body),
    );
  }
}
