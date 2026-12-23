/// The People reads and what the reader may do with them (the web's
/// `features/people/queries.ts`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Branch, Department, Employee, LinkableUser, UserAccess, UserPublic;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/capability_catalog.dart' show bilingual;
import '../users/users_data.dart';
import 'people.dart';

/// `GET /staff/employees`: every staff record, whatever its state.
final employeesProvider = FutureProvider.autoDispose<List<Employee>>((ref) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/staff/employees'));
  return ref.watch(apiProvider).staff.listEmployees();
});

final departmentsProvider = FutureProvider.autoDispose<List<Department>>((ref) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/staff/departments'));
  return ref.watch(apiProvider).staff.listDepartments();
});

/// Accounts not on the staff records yet.
final linkableUsersProvider = FutureProvider.autoDispose<List<LinkableUser>>((
  ref,
) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/staff/employees/linkable'));
  return ref.watch(apiProvider).staff.linkableUsers();
});

/// A person changed: the accounts, who holds which role, and everything under
/// staff. Take the bus before the write's await.
void invalidatePeople(RealtimeBus bus) =>
    bus.invalidate(const ['/users', '/authz/users', '/authz/roles', '/staff']);

/// What the reader may see and do with people. Accounts follow
/// `staff.users.*`, staff records `hr.staff.*` in a business that has Dawam,
/// pay `hr.payroll.edit` at every branch; none of them implies another.
class PeopleCan {
  PeopleCan(Authz a, {required this.dawam})
    : ready = a.ready,
      accounts = a.can(Cap.staffUsersRead),
      staff = dawam && a.can(Cap.hrStaffRead),
      roles = a.canAny(const [Cap.staffPermissionsRead, Cap.staffRolesManage]),
      access = a.canAny(const [
        Cap.staffPermissionsRead,
        Cap.staffPermissionsEdit,
      ]),
      review = a.can(Cap.approvalsReview),
      addAccount = a.can(Cap.staffUsersCreate),
      editAccount = a.can(Cap.staffUsersEdit),
      deleteAccount = a.can(Cap.staffUsersDelete),
      addStaff = dawam && a.can(Cap.hrStaffCreate),
      editStaff = dawam && a.can(Cap.hrStaffEdit),
      endStaff = dawam && a.can(Cap.hrStaffDelete),
      setPay = dawam && a.canEverywhere(Cap.hrPayrollEdit);

  final bool ready;
  final bool dawam;
  final bool accounts;
  final bool staff;
  final bool roles;

  /// Read someone's access, permission by permission.
  final bool access;
  final bool review;
  final bool addAccount;
  final bool editAccount;
  final bool deleteAccount;
  final bool addStaff;
  final bool editStaff;
  final bool endStaff;

  /// The server drops a salary from anyone else.
  final bool setPay;
}

final peopleCanProvider = Provider<PeopleCan>(
  (ref) => PeopleCan(
    ref.watch(authzProvider),
    dawam:
        ref.watch(orgModulesProvider).has(OrgModule.dawam) &&
        planHasFeature(ref.watch(planFeaturesProvider), 'dawam'),
  ),
);

/// Everyone the reader may see: accounts and staff records, joined.
class People {
  const People({
    required this.people,
    required this.loading,
    required this.error,
    required this.fetching,
    required this.rolesOf,
    required this.placesOf,
  });

  final List<Person> people;
  final bool loading;

  /// Either list failed: half the answer would show someone without their
  /// account, or without their staff record.
  final Object? error;
  final bool fetching;

  /// The roles someone holds, by their real names.
  final List<({String value, String name})> Function(Person) rolesOf;

  /// Where they work, in words; null when it isn't known.
  final String? Function(Person) placesOf;
}

typedef _Held = ({
  String id,
  String name,
  bool everywhere,
  List<String> branches,
});

final peopleProvider = Provider.autoDispose<People>((ref) {
  final t = ref.watch(tProvider);
  final lang = ref.watch(localeProvider);
  final orgId = ref.watch(orgIdProvider);
  final can = ref.watch(peopleCanProvider);
  final accountsQ = orgId == null || !can.accounts
      ? const AsyncData<List<UserPublic>>([])
      : ref.watch(usersListProvider(orgId));
  final staffQ = orgId == null || !can.staff
      ? const AsyncData<List<Employee>>([])
      : ref.watch(employeesProvider);
  final roles = orgId == null || !can.roles
      ? const <Never>[]
      : ref.watch(accessRolesProvider).value ?? const [];
  final branches = ref.watch(branchesProvider).value ?? const <Branch>[];

  final accounts = accountsQ.value ?? const <UserPublic>[];
  // Until the server sends each account's roles with the list, the few who may
  // hold a role the business made are asked for by themselves.
  final asked = <String, UserAccess>{
    if (can.access)
      for (final id in rolesToAsk(accounts, roles))
        if (ref.watch(userAccessProvider((id: id, branchId: null))).value
            case final a?)
          id: a,
  };
  List<_Held>? held(UserPublic a) {
    final own = a.roles;
    if (own != null) {
      return [
        for (final r in own)
          (
            id: r.roleId,
            name: bilingual(r.nameEn, r.nameAr, lang),
            everywhere: r.allBranches,
            branches: r.branchIds,
          ),
      ];
    }
    return [
      for (final r in asked[a.id]?.assignments ?? const [])
        (
          id: r.roleId,
          name: bilingual(r.roleNameEn, r.roleNameAr, lang),
          everywhere: r.allBranches,
          branches: r.branchIds,
        ),
    ];
  }

  List<({String value, String name})> rolesOf(Person p) {
    final a = p.account;
    final kind = a?.role.value ?? p.employee?.role;
    if (kind == null) return const [];
    final own = a == null ? null : held(a);
    if (own != null && own.isNotEmpty) {
      return [for (final r in own) (value: r.id, name: r.name)];
    }
    final system = roles.where((r) => r.isSystem && r.kind == kind).firstOrNull;
    return [
      system == null
          ? (value: 'kind:$kind', name: t('roles.$kind', defaultValue: kind))
          : (
              value: system.id,
              name: bilingual(system.nameEn, system.nameAr, lang),
            ),
    ];
  }

  String? placesOf(Person p) {
    final a = p.account;
    final own = a == null ? null : held(a);
    if ((own?.any((r) => r.everywhere) ?? false) ||
        (a != null && everywhereAlways(a.role.value))) {
      return t('access.allBranches');
    }
    final ids = own != null && own.isNotEmpty
        ? {for (final r in own) ...r.branches}
        : {...?p.employee?.branchIds};
    final names = [
      for (final b in branches)
        if (ids.contains(b.id)) b.name,
    ];
    return names.isEmpty ? null : names.join(t('common.listSeparator'));
  }

  final error = accountsQ.failedFirst
      ? accountsQ.error
      : staffQ.failedFirst
      ? staffQ.error
      : null;
  return People(
    people: joinPeople(accounts, staffQ.value ?? const []),
    loading: accountsQ.awaitingFirst || staffQ.awaitingFirst,
    error: error,
    fetching: accountsQ.isLoading || staffQ.isLoading,
    rolesOf: rolesOf,
    placesOf: placesOf,
  );
});

/// Reads both lists again (Retry).
void retryPeople(WidgetRef ref) {
  final orgId = ref.read(orgIdProvider);
  if (orgId != null) ref.invalidate(usersListProvider(orgId));
  ref.invalidate(employeesProvider);
}
