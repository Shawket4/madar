/// The sell area's pages (`/orders`, `/floor`, `/bookings`, `/tills`,
/// `/customers`), all in the POS module.
///
/// Rights: the shell gates each page by its nav entry (`orders.read`,
/// `floor.layout.read`, `bookings.read`, `till.read`, `customers.view`), so no
/// route here carries `caps`. A customer's own page is the exception: either
/// side of a person opens it, and it asks itself. Old addresses (`/shifts`,
/// `/order-flow`) are the shell's redirects.
///
/// Each unit reads its own search params in its page's `route` builder.
library;

import 'package:dashboard_core/dashboard_core.dart';

import 'bookings/bookings_page.dart';
import 'customers/customer_page.dart';
import 'customers/customers_page.dart';
import 'floor/floor_page.dart';
import 'orders/orders_page.dart';
import 'tills/tills_page.dart';

const List<DashRoute> sellRoutes = [
  DashRoute(
    path: '/orders',
    builder: OrdersPage.route,
    titleKey: 'nav.orders',
    titleFallback: 'Orders',
    whoKey: 'orderFlow.noAccess',
    module: OrgModule.pos,
    prefetch: OrdersPage.prefetch,
    // "All orders" or "In progress" (`/order-flow` is redirected there).
    rememberQuery: ['tab'],
  ),
  DashRoute(
    path: '/floor',
    builder: FloorPage.route,
    prefetch: FloorPage.prefetch,
    titleKey: 'floor.title',
    titleFallback: 'Floor',
    module: OrgModule.pos,
  ),
  DashRoute(
    path: '/bookings',
    builder: BookingsPage.route,
    prefetch: BookingsPage.prefetch,
    titleKey: 'bookings.title',
    titleFallback: 'Bookings',
    module: OrgModule.pos,
  ),
  DashRoute(
    path: '/tills',
    builder: TillsPage.route,
    titleKey: 'nav.tills',
    titleFallback: 'Tills',
    module: OrgModule.pos,
    prefetch: TillsPage.prefetch,
    // The list's filters live in the URL (SELL-TIL-008); `report` is the
    // open panel, not a filter. A teller or a device is one branch's.
    rememberQuery: ['status', 'teller', 'device', 'flagged'],
    branchQuery: ['teller', 'device'],
  ),
  DashRoute(
    path: '/customers',
    builder: CustomersPage.route,
    prefetch: CustomersPage.prefetch,
    titleKey: 'customers.title',
    titleFallback: 'Customers',
    whoKey: 'customers.noAccess',
    module: OrgModule.pos,
  ),
  // One customer. No module here: Members opens it too, in a shop that has
  // the loyalty programme and no POS; the page asks for either side's rights.
  DashRoute(
    path: '/customers/:customerId',
    builder: CustomerPage.route,
    prefetch: CustomerPage.prefetch,
    titleKey: 'customers.customer',
    titleFallback: 'Customer',
    whoKey: 'customers.noAccess',
  ),
];
