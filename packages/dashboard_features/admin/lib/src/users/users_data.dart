/// The Users unit's reads, its invalidation rules and the rules its screens
/// compute in the browser (web `features/users/{users-page,user-dialog,
/// branch-assign-dialog,util}.tsx`, `features/access/person-access-sheet.tsx`).
///
/// Reads shared with other admin pages keep the web's one cache key: the
/// org's branches are `adminBranchesProvider` (`/branches?org_id=`), the org
/// list is `orgsListProvider` (`/orgs`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        BranchKind,
        CapabilityAccess,
        RoleView,
        UserAccess,
        UserBranch,
        UserPublic,
        UserRole;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `GET /users?org_id=<org>` (listUsers): every account of the org,
/// unpaginated (ADM-USR-005). The web's `prefetchRoute('/access/users')`
/// warms exactly this key.
final usersListProvider = FutureProvider.autoDispose
    .family<List<UserPublic>, String>((ref, orgId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/users?org_id=$orgId'));
      return ref.watch(apiProvider).users.listUsers(orgId: orgId);
    });

/// `GET /users/{id}/branches` (listUserBranches): the branches a person is
/// assigned to (ADM-USR-034).
final userBranchesProvider = FutureProvider.autoDispose
    .family<List<UserBranch>, String>((ref, userId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/users/$userId/branches'));
      return ref.watch(apiProvider).users.listUserBranches(id: userId);
    });

/// The access read's key: the person and the branch it reads at (null = All
/// branches), the web's `useUserAccess(id, branchId ? {branch_id} : undefined)`.
typedef UserAccessKey = ({String id, String? branchId});

/// `GET /authz/users/{id}[?branch_id=]` (userAccess) (ADM-USR-038, 043).
final userAccessProvider = FutureProvider.autoDispose
    .family<UserAccess, UserAccessKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/authz/users/${k.id}'));
      return ref
          .watch(apiProvider)
          .authz
          .userAccess(id: k.id, branchId: k.branchId);
    });

/// `GET /authz/roles` (listRoles): the roles the access sheet's Roles editor
/// offers (ADM-USR-041).
final accessRolesProvider = FutureProvider.autoDispose<List<RoleView>>((ref) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/authz/roles'));
  return ref.watch(apiProvider).authz.listRoles();
});

/// The web's `invalidateUsers()`: every read whose key starts with `/users`
/// (the list, every person's branch assignments). Takes the bus read before
/// the write's await, so a page closed mid-save still refreshes.
void invalidateUsers(RealtimeBus bus) => bus.invalidate(const ['/users']);

// ── rules the browser computes ─────────────────────────────────────────────

/// Every role, in the web's `ALL_ROLES` order.
const List<UserRole> allUserRoles = [
  UserRole.superAdmin,
  UserRole.orgAdmin,
  UserRole.branchManager,
  UserRole.teller,
  UserRole.waiter,
  UserRole.kitchen,
  UserRole.production,
];

/// A Production person (C3, C6): email + password like a manager, never a
/// PIN, never a till; they work in Production by Madar.
bool isProductionRole(UserRole role) => role == UserRole.production;

/// A till role (`POS_ROLES`): the PIN is what they need; email and password
/// are optional.
bool isTillRole(UserRole role) =>
    role == UserRole.teller ||
    role == UserRole.waiter ||
    role == UserRole.kitchen;

/// The Role select's options by the viewer's role (ADM-USR-022): a super
/// admin every role, a branch manager the till roles, anyone else all but
/// Super Admin. Production is offered only when the org runs the factory
/// module ([factory], C6).
List<UserRole> roleOptionsFor(String? viewerRole, {bool factory = false}) {
  final all = switch (viewerRole) {
    'super_admin' => allUserRoles,
    'branch_manager' => const [
      UserRole.teller,
      UserRole.waiter,
      UserRole.kitchen,
      UserRole.production,
    ],
    _ => [
      for (final r in allUserRoles)
        if (r != UserRole.superAdmin) r,
    ],
  };
  return [
    for (final r in all)
      if (r != UserRole.production || factory) r,
  ];
}

/// The locations a person given a role of [roleKind] starts with: a
/// Production role starts at the org's factory locations (C6; "All
/// branches" stays one tick away); any other kind starts with none.
List<String> defaultBranchIdsFor(String roleKind, List<Branch> branches) =>
    roleKind == RoleKind.production
    ? [
        for (final b in branches)
          if (b.kind == BranchKind.factory_) b.id,
      ]
    : const [];

/// How high a role stands (`RANK`, the server's `may_give_kind`): the till
/// roles share the bottom rung.
int roleRank(String role) => switch (role) {
  'super_admin' => 4,
  'org_admin' => 3,
  'branch_manager' => 2,
  _ => 1,
};

/// What the signed-in person ([viewerId], [viewerRole]) may do to [target]'s
/// account (the web's `accountReach`). It mirrors the server's guards, so the
/// page never offers a click that ends in a 403: nobody deletes themselves
/// (their own row offers Edit only); Madar and an owner manage everyone up to
/// their own rank; anyone else manages only people strictly below them (a
/// branch manager: the till roles). The page adds the capabilities
/// (`staff.users.edit` / `staff.users.delete`) on top.
({bool edit, bool delete}) accountReach({
  required String? viewerId,
  required String? viewerRole,
  required UserPublic target,
}) {
  if (viewerId == null || viewerRole == null) {
    return (edit: false, delete: false);
  }
  if (viewerId == target.id) return (edit: true, delete: false);
  final mine = roleRank(viewerRole);
  final theirs = roleRank(target.role.toJson());
  final owner = viewerRole == 'super_admin' || viewerRole == 'org_admin';
  final may = owner ? theirs <= mine : theirs < mine;
  return (edit: may, delete: may);
}

/// The Role field's options (the web's `roleChoices`): what the viewer may
/// give, plus the person's own [current] role, so the field always shows what
/// they are (a branch manager's own row used to show an empty Role, their
/// role not being one they may give). In the [allUserRoles] order.
List<UserRole> roleChoices(List<UserRole> offered, UserRole? current) =>
    current == null || offered.contains(current)
    ? offered
    : [
        for (final r in allUserRoles)
          if (r == current || offered.contains(r)) r,
        // A role this build does not know yet still shows.
        if (!allUserRoles.contains(current)) current,
      ];

/// The shortest password the server takes (`PASSWORD_TOO_SHORT`), as signup
/// already had it.
const int passwordMinLength = 8;

/// Whether the Assign branches row action shows for [user] (ADM-USR-013):
/// by the row's role only.
bool assignableRole(UserRole role) =>
    role == UserRole.branchManager ||
    isTillRole(role) ||
    isProductionRole(role);

/// How many accounts hold [role] (the stat cards, ADM-USR-006).
int roleCount(List<UserPublic> users, UserRole role) =>
    users.where((u) => u.role == role).length;

/// A person's override effect at the chosen branch (`effectOf`): their
/// override there, else "inherit".
String effectAt(CapabilityAccess row, String? branchId) {
  for (final o in row.overrides) {
    if (o.branchId == branchId) return o.effect;
  }
  return 'inherit';
}

/// The machine codes `locked_reason` carries (ADM-USR-039).
const Set<String> lockedReasonCodes = {
  'self',
  'owner',
  'not_dominant',
  'not_above',
  'missing_authority',
};

/// The locked note's words: the code worded (see the divergence log; the web
/// prints the raw code), else the generic sentence.
String lockedReasonText(String? reason, Translator t) =>
    reason != null && lockedReasonCodes.contains(reason)
    ? t('access.lockedReasons.$reason')
    : t('access.locked');

/// The web's `prefetchRoute('/access/users')` (also `/users`, `/access`,
/// `/permissions`, `/access/roles`): the org's users, the key the page reads.
void prefetchUsers(DashPrefetcher warm, Scope s) {
  if (s.orgId case final orgId?) warm(usersListProvider(orgId));
}
