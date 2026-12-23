/// `/customers` (the web's `features/customers/customers-page.tsx`, SELL-CUS
/// rows): everybody the shop knows. A row opens the person's own page
/// (`customer_page.dart`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'customers_data.dart';
import 'customers_list.dart';

class CustomersPage extends StatelessWidget {
  const CustomersPage({super.key});

  /// The route's builder (routes.dart points here).
  static Widget route(BuildContext context, GoRouterState state) =>
      const CustomersPage();

  /// The list's first window, unfiltered, and the org's programme (for the
  /// balance column), as the list keys them on mount, for whoever may see
  /// customers.
  static void prefetch(DashPrefetcher warm, Scope scope) {
    final access = warm.read(peopleAccessProvider);
    if (access.ready && !access.canViewCustomers) return;
    warm(
      customersListProvider(
        customersPageKey(
          q: '',
          member: null,
          source: null,
          pageIndex: 0,
          size: warm.read(pageSizeProvider),
        ),
      ),
    );
    if (access.canReadProgram) {
      warm(loyaltySettingsProvider(null));
      // The word a balance is counted in ("5 items").
      warm(loyaltyTracksProvider);
    }
  }

  @override
  Widget build(BuildContext context) => const CustomersList();
}
