/// The factory area's pages (`/factory/today`, `/factory/orders`,
/// `/factory/orders/:orderId`, `/factory/products`, `/factory/reports`) with the caps of
/// the nav (any-of) and the `factory` module; `/factory` goes to Today.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'orders/order_page.dart';
import 'orders/orders_page.dart';
import 'products/products_page.dart';
import 'reports/reports_page.dart';
import 'shared/factory_data.dart';
import 'today/today_page.dart';

Widget _today(BuildContext c, GoRouterState s) => const TodayPage();
Widget _orders(BuildContext c, GoRouterState s) => const OrdersPage();
Widget _products(BuildContext c, GoRouterState s) => const ProductsPage();
Widget _order(BuildContext c, GoRouterState s) =>
    ProductionOrderPage(orderId: s.pathParameters['orderId']!);
Widget _reports(BuildContext c, GoRouterState s) => const ReportsPage();

const List<DashRoute> factoryRoutes = [
  DashRoute(
    path: '/factory',
    redirect: _toToday,
    module: OrgModule.factory,
    caps: [Cap.productionOrdersRead],
  ),
  DashRoute(
    path: '/factory/today',
    builder: _today,
    titleKey: 'nav.factoryToday',
    titleFallback: 'Today',
    caps: [Cap.productionOrdersRead],
    module: OrgModule.factory,
    prefetch: _prefetchLocations,
  ),
  DashRoute(
    path: '/factory/orders',
    builder: _orders,
    titleKey: 'nav.factoryOrders',
    titleFallback: 'Production orders',
    caps: [Cap.productionOrdersRead],
    module: OrgModule.factory,
    prefetch: _prefetchOrders,
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/factory/orders/:orderId',
    builder: _order,
    titleKey: 'nav.factoryOrders',
    titleFallback: 'Production orders',
    caps: [Cap.productionOrdersRead],
    module: OrgModule.factory,
    prefetch: _prefetchOrder,
  ),
  DashRoute(
    path: '/factory/products',
    builder: _products,
    titleKey: 'nav.factoryProducts',
    titleFallback: 'Products and recipes',
    caps: [Cap.productionBomsRead],
    module: OrgModule.factory,
    prefetch: _prefetchLocations,
    rememberQuery: ['q'],
  ),
  DashRoute(
    path: '/factory/reports',
    builder: _reports,
    titleKey: 'nav.factoryReports',
    titleFallback: 'Reports',
    caps: [Cap.productionOrdersRead],
    module: OrgModule.factory,
    prefetch: _prefetchLocations,
  ),
];

String? _toToday(BuildContext context, GoRouterState state) => '/factory/today';

/// Every page starts with the org's factories.
void _prefetchLocations(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId != null) warm(productionLocationsProvider(orgId));
}

/// The factories and the factory's orders (every status), the list's key.
void _prefetchOrders(DashPrefetcher warm, Scope s) {
  _prefetchLocations(warm, s);
  final b = s.branchId;
  if (b != null) {
    warm(
      productionOrdersProvider((
        branchId: b,
        status: null,
        limit: ordersWindow,
      )),
    );
  }
}

/// An order's own page.
void _prefetchOrder(DashPrefetcher warm, Scope s) {
  if (warm.params['orderId'] case final id?) warm(productionOrderProvider(id));
}
