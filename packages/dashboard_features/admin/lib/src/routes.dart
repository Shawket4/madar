/// The admin area's pages: Branches and a branch's own page, People (everyone,
/// roles, review), a person's own page and Add person, and Organizations
/// (Madar only). Old addresses are the shell's redirects.
///
/// No route guard: a page says for itself what a person may not see
/// (`Restricted`), and its tabs gate themselves; the server refuses the rest.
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
import 'people/add_person_page.dart';
import 'people/people_data.dart';
import 'people/people_page.dart';
import 'people/person_page.dart';
import 'review/review_data.dart' show reviewFlagsProvider;
import 'users/users_data.dart';

Widget _orgs(BuildContext context, GoRouterState state) => const OrgsPage();

Widget _branches(BuildContext context, GoRouterState state) =>
    const BranchesPage();

/// Another branch is another page: its form, its lists.
Widget _branch(BuildContext context, GoRouterState state) {
  final id = state.pathParameters['branchId']!;
  return BranchPage(key: ValueKey(id), branchId: id);
}

Widget _people(BuildContext context, GoRouterState state) => const PeoplePage();

Widget _addPerson(BuildContext context, GoRouterState state) {
  final user = state.uri.queryParameters['user'];
  return AddPersonPage(key: ValueKey(user));
}

/// Another person is another page: nothing typed for one is saved on another.
Widget _person(BuildContext context, GoRouterState state) {
  final id = state.pathParameters['personId']!;
  return PersonPage(key: ValueKey(id), personId: id);
}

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
    path: PeoplePage.path,
    builder: _people,
    titleKey: 'people.title',
    titleFallback: 'People',
    whoKey: 'people.noAccess',
    rememberQuery: ['role', 'dept', 'status', 'q'],
    prefetch: _prefetchPeople,
  ),
  // Before the person's own page: "new" is nobody's id.
  DashRoute(
    path: AddPersonPage.path,
    builder: _addPerson,
    titleKey: 'people.add',
    titleFallback: 'Add person',
    whoKey: 'people.noAdd',
    prefetch: _prefetchPeopleLists,
  ),
  DashRoute(
    path: PersonPage.path,
    builder: _person,
    titleKey: 'people.title',
    titleFallback: 'People',
    whoKey: 'people.noAccess',
    prefetch: _prefetchPeopleLists,
  ),
];

/// The tab the address opens, as the page picks it.
void _prefetchPeople(DashPrefetcher warm, Scope s) {
  switch (peopleTabOf(warm.query['tab'], warm.read(peopleCanProvider))) {
    case PeopleTab.everyone:
      _prefetchPeopleLists(warm, s);
    case PeopleTab.roles:
      warm(accessRolesProvider);
    case PeopleTab.review:
      warm(reviewFlagsProvider(false));
    case null:
      break;
  }
}

/// The two lists people are joined from, and the roles they are named by.
void _prefetchPeopleLists(DashPrefetcher warm, Scope s) {
  final can = warm.read(peopleCanProvider);
  final orgId = s.orgId;
  if (orgId == null) return;
  if (can.accounts) warm(usersListProvider(orgId));
  if (can.staff) {
    warm(employeesProvider);
    warm(departmentsProvider);
  }
  if (can.roles) warm(accessRolesProvider);
}

/// The web's `prefetchRoute('/orgs')`.
void _prefetchOrgs(DashPrefetcher warm, Scope s) =>
    warm(orgsListProvider((plan: null, source: null)));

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
