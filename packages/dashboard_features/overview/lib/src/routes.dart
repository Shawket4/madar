/// The overview area's pages (`/`, `/setup`, and `/onboarding` from old
/// links landing on Setup) with the web's capabilities (any-of, from the
/// generated nav and settings nav) and module.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'home/home_page.dart';
import 'home/home_providers.dart';
import 'setup/checks.dart';
import 'setup/setup_page.dart';

const List<DashRoute> overviewRoutes = [
  DashRoute(path: '/', builder: _home, prefetch: _prefetchHome),
  DashRoute(path: SetupPage.path, builder: _setup, prefetch: _prefetchSetup),
  // The full-screen wizard is gone; its old links open Shop health.
  DashRoute(path: '/onboarding', redirect: _toSetup),
];

Widget _setup(BuildContext context, GoRouterState state) => const SetupPage();

String? _toSetup(BuildContext context, GoRouterState state) => SetupPage.path;

void _prefetchSetup(DashPrefetcher warm, Scope s) {
  if (s.orgId case final org?) warm(readinessProvider(org));
}

Widget _home(BuildContext context, GoRouterState state) => const HomeRoute();

/// The web's `prefetchRoute('/')`: the branch's sales and open tills when
/// one is picked; the org's trend, branch comparison, margin watch and
/// delivery sales when an org is in scope (`HomeData` and the cards'
/// own reads, with the keys they watch).
void _prefetchHome(DashPrefetcher warm, Scope s) {
  final b = s.branchId;
  if (b != null) {
    warm(homeBranchSalesProvider(s.branchRange));
    if (warm.read(authzProvider).can(Cap.tillRead)) {
      warm(homeOpenTillsProvider(b));
    }
  }
  if (warm.read(authzStateProvider).can(Cap.paymentMethodsRead)) {
    warm(shopPaymentMethodsProvider);
  }
  if (s.orgId != null) {
    warm(homeTimeseriesProvider(s.series));
    warm(homeComparisonProvider(s.orgRange));
    final features = warm.read(planFeaturesProvider);
    if ((features?.contains('inventory') ?? true) &&
        warm.read(authzProvider).can(Cap.recipesRead)) {
      warm(homeMarginWatchProvider(s.scopeRange));
    }
    if (features?.contains('online') ?? true) {
      warm(homeDeliveryProvider(s.scopeRange));
    }
    if (warm.read(authzProvider).can(Cap.orgSettingsEdit)) {
      warm(readinessProvider(s.orgId!));
    }
  }
}
