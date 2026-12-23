/// The admin area's pages (`/orgs`, `/branches` and a branch's own page,
/// `/access/users`, `/access/roles`, `/access/review`).
///
/// Page gates are the web's own, which are NOT its nav gates: none of these
/// web routes has a route guard or a `<Restricted>` wrapper, so whoever
/// reaches the URL sees the page frame and the server refuses what they may
/// not read (Organizations ADM-ORG-004, Review ADM-REV-004, …); the nav's
/// leaf rules (platform only, `branches.read`, …) live in the generated nav.
/// The one page that gates itself, Roles & Permissions (ADM-ROL-001), does it
/// inside the page so the Access tabs stay above the refusal. A
/// branch's tabs gate themselves (`branch_tabs.dart`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'branches/branch_page.dart';
import 'branches/branch_tabs.dart';
import 'branches/branches_data.dart' show branchTimezonesProvider;
import 'branches/branches_page.dart';
import 'delivery/delivery_data.dart';
import 'devices/devices_data.dart';
import 'kitchen/kitchen_data.dart';
import 'orgs/orgs_page.dart';
import 'orgs/orgs_providers.dart';
import 'review/review_data.dart' show reviewFlagsProvider;
import 'review/review_page.dart';
import 'roles/roles_data.dart' show prefetchRoles;
import 'roles/roles_page.dart';
import 'users/users_data.dart' show prefetchUsers;
import 'users/users_page.dart';

Widget _orgs(BuildContext context, GoRouterState state) => const OrgsPage();

Widget _branches(BuildContext context, GoRouterState state) =>
    const BranchesPage();

/// Another branch is another page: its form, its lists.
Widget _branch(BuildContext context, GoRouterState state) {
  final id = state.pathParameters['branchId']!;
  return BranchPage(key: ValueKey(id), branchId: id);
}

Widget _users(BuildContext context, GoRouterState state) => const UsersPage();

Widget _roles(BuildContext context, GoRouterState state) => const RolesPage();

Widget _review(BuildContext context, GoRouterState state) => const ReviewPage();

const List<DashRoute> adminRoutes = [
  DashRoute(
    path: OrgsPage.path,
    builder: _orgs,
    titleKey: 'nav.orgs',
    titleFallback: 'Organizations',
    // The web only hides it from the nav; a deep link loads a page whose
    // every call the server refuses. Restricted instead (shell contract).
    platformOnly: true,
    prefetch: _prefetchOrgs,
  ),
  DashRoute(
    path: BranchesPage.path,
    builder: _branches,
    titleKey: 'nav.branches',
    titleFallback: 'Branches',
    prefetch: _prefetchBranches,
  ),
  DashRoute(
    path: BranchPage.path,
    builder: _branch,
    titleKey: 'nav.branches',
    titleFallback: 'Branches',
    prefetch: _prefetchBranch,
  ),
  DashRoute(
    path: UsersPage.path,
    builder: _users,
    titleKey: 'nav.users',
    titleFallback: 'Users',
    prefetch: prefetchUsers,
  ),
  DashRoute(
    path: RolesPage.path,
    builder: _roles,
    titleKey: 'nav.rolesPermissions',
    titleFallback: 'Roles & Permissions',
    prefetch: prefetchRoles,
  ),
  DashRoute(
    path: ReviewPage.path,
    builder: _review,
    titleKey: 'access.review.title',
    titleFallback: 'Review',
    prefetch: _prefetchReview,
  ),
];

/// No web `prefetchRoute` case: resting on the Access "Review" tab warms the
/// open flags the page mounts with (ADM-REV-001 intent).
void _prefetchReview(DashPrefetcher warm, Scope s) =>
    warm(reviewFlagsProvider(false));

/// The web's `prefetchRoute('/orgs')`.
void _prefetchOrgs(DashPrefetcher warm, Scope s) => warm(orgsListProvider);

/// The web's `prefetchRoute('/branches')`: the org's branches (core's
/// `branchesProvider`, the page's read).
void _prefetchBranches(DashPrefetcher warm, Scope s) {
  if (s.orgId != null) warm(branchesProvider);
}

/// A branch's page: the list it is found in, and the reads of the tab the
/// address asks for.
void _prefetchBranch(DashPrefetcher warm, Scope s) {
  final orgId = s.orgId;
  if (orgId == null) return;
  warm(branchesProvider);
  final id = warm.params['branchId'];
  if (id == null) return;
  switch (BranchTab.of(warm.query['tab'])) {
    case BranchTab.devices:
      warm(devicesListProvider(id));
      if (warm.read(authzProvider).can(Cap.branchesEdit)) {
        warm(activationCodesProvider(id));
      }
    case BranchTab.kitchen:
      warm(kitchenStationsProvider(id));
      warm(kitchenRoutesProvider(id));
      warm(kitchenRoutingModeProvider(id));
      warm(kitchenPlanProvider(id));
      warm(kitchenCategoriesProvider(orgId));
      warm(kitchenItemsProvider(orgId));
    case BranchTab.delivery:
      warm(deliverySettingsProvider(id));
      warm(deliveryZonesProvider(id));
      warm(deliveryDiscountsProvider(orgId));
    case BranchTab.details || null:
      warm(branchTimezonesProvider);
  }
}
