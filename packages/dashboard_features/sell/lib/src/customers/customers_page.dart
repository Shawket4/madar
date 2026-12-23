/// `/customers` (the web's `features/customers/customers-page.tsx`, SELL-CUS
/// rows): everybody the shop knows. A row opens the person's own page
/// (`customer_page.dart`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'customers_data.dart';
import 'customers_list.dart';

class CustomersPage extends ConsumerWidget {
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
    if (access.canReadProgram) warm(loyaltySettingsProvider(null));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(peopleAccessProvider);
    // The page's own gate (SELL-CUS-002), once permissions are known; the
    // route has no capability, so the shell's generic gate does not answer
    // first.
    final t = ref.watch(tProvider);
    if (!access.ready) {
      // Not known yet: the page's name, no button and no read.
      return DashPageScope(
        branch: false,
        dates: false,
        child: DashListPage(
          title: t('customers.title'),
          description: t('customers.subtitle'),
          child: const SizedBox.shrink(),
        ),
      );
    }
    if (!access.canViewCustomers) {
      return Restricted(
        title: t('nav.customers'),
        who: t('customers.noAccess'),
      );
    }
    return const CustomersList();
  }
}
