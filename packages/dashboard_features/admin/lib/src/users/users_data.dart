/// The accounts' reads, and the rules about them the screens compute (the
/// web's `features/users/util.ts`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        Branch,
        BranchKind,
        CapabilityAccess,
        RoleView,
        UserAccess,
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

/// The shortest password the server takes (`PASSWORD_TOO_SHORT`), as signup
/// already had it.
const int passwordMinLength = 8;

/// A person's override effect at the chosen branch (`effectOf`): their
/// override there, else "inherit".
String effectAt(CapabilityAccess row, String? branchId) {
  for (final o in row.overrides) {
    if (o.branchId == branchId) return o.effect;
  }
  return 'inherit';
}

/// The words of "inherit" at the chosen branch: a setting for all branches is
/// what counts there until the branch has its own, else what the roles say.
String inheritKey(CapabilityAccess row, String? branchId) {
  if (branchId != null) {
    final everywhere = effectAt(row, null);
    if (everywhere == 'allow') return 'access.inheritAllowed';
    if (everywhere == 'deny') return 'access.inheritDenied';
  }
  return row.fromRoles.isNotEmpty ? 'access.inheritOn' : 'access.inheritOff';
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
