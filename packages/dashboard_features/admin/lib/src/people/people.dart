/// One person: their Madar account, their staff record (Dawam), or both (the
/// web's `features/people/people.ts`). The server keeps the two apart;
/// `employee.user_id` is what joins them. No widget here.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show Employee, RoleView, UserPublic, UserRole;

import '../users/users_data.dart' show allUserRoles, passwordMinLength;

class Person {
  const Person({
    required this.id,
    required this.name,
    this.phone,
    this.account,
    this.employee,
  });

  /// The account's id, else the staff record's: `/people/:personId`.
  final String id;
  final String name;
  final String? phone;
  final UserPublic? account;
  final Employee? employee;
}

/// Whether this server empties an email or a phone sent as null
/// (`null_clears`); it came in the same release as `has_pin`.
bool emptiesOnNull(UserPublic account) => account.hasPin != null;

String? _text(String? s) => s == null || s.isEmpty ? null : s;

/// One row per person, by name. A staff record whose account the reader may
/// not see stays a row of its own.
List<Person> joinPeople(List<UserPublic> accounts, List<Employee> employees) {
  final byUser = {
    for (final e in employees)
      if (e.userId != null) e.userId!: e,
  };
  final seen = {for (final a in accounts) a.id};
  return [
    for (final a in accounts)
      Person(
        id: a.id,
        name: a.name,
        phone: _text(a.phone) ?? _text(byUser[a.id]?.phone),
        account: a,
        employee: byUser[a.id],
      ),
    for (final e in employees)
      if (e.userId == null || !seen.contains(e.userId))
        Person(id: e.id, name: e.name, phone: _text(e.phone), employee: e),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// `/people/:personId` opens on either record's id.
Person? findPerson(List<Person> people, String id) {
  for (final p in people) {
    if (p.id == id || p.employee?.id == id || p.employee?.userId == id) {
      return p;
    }
  }
  return null;
}

enum SignIn {
  dashboard('monitor'),
  till('store'),
  production('factory'),
  staffApp('smartphone');

  const SignIn(this.icon);
  final String icon;
  String get key => 'people.signIn_${this == staffApp ? 'staff_app' : name}';
}

const _dashboardRoles = [
  UserRole.superAdmin,
  UserRole.orgAdmin,
  UserRole.branchManager,
];

/// What someone can sign in to today. An account switched off opens nothing,
/// nor does the staff app once someone is suspended or has left. Without the
/// server's `has_pin` / `has_password`, only the credential the role cannot be
/// created without counts, so nothing is claimed that might not be there.
List<SignIn> signInsOf(Person p) {
  final a = p.account;
  final e = p.employee;
  return [
    if (a != null && a.isActive)
      if (a.role == UserRole.production)
        SignIn.production
      else ...[
        if (a.hasPassword ?? _dashboardRoles.contains(a.role)) SignIn.dashboard,
        if (a.hasPin ??
            (a.role == UserRole.teller || a.role == UserRole.waiter))
          SignIn.till,
      ],
    if (e != null && e.appAccess && e.employmentStatus == 'active')
      SignIn.staffApp,
  ];
}

enum PersonStatus {
  active('common.active'),
  off('people.status_off'),
  suspended('staff.statusSuspended'),
  terminated('staff.statusTerminated');

  const PersonStatus(this.key);
  final String key;

  static PersonStatus? of(String? name) {
    for (final s in values) {
      if (s.name == name) return s;
    }
    return null;
  }
}

/// Where they stand, worst last. Employment ended and an account still on are
/// both shown: that person can still sign in.
List<PersonStatus> statusesOf(Person p) {
  final a = p.account;
  final work = PersonStatus.of(p.employee?.employmentStatus);
  final left =
      work == PersonStatus.suspended || work == PersonStatus.terminated;
  return [
    if (a != null) a.isActive ? PersonStatus.active : PersonStatus.off,
    if (left)
      work!
    else if (p.employee != null && a == null)
      PersonStatus.active,
  ];
}

bool matchesStatus(Person p, PersonStatus? s) =>
    s == null ||
    (s == PersonStatus.active
        ? statusesOf(p).every((x) => x == s)
        : statusesOf(p).contains(s));

// ── roles ─────────────────────────────────────────────────────────────────

/// The kinds of role someone may be given here. A kitchen has no accounts (a
/// kitchen screen is set up once with a code), so nobody new is given that
/// one; whoever holds a kind keeps seeing it.
List<UserRole> kindsOffered({
  required String? viewer,
  required bool factory,
  required bool waiters,
  Set<String> held = const {},
}) => [
  for (final k in allUserRoles)
    if (held.contains(k.value) ||
        (k != UserRole.kitchen &&
            switch (viewer) {
              'super_admin' => true,
              'org_admin' => k != UserRole.superAdmin,
              _ =>
                k == UserRole.teller ||
                    k == UserRole.waiter ||
                    k == UserRole.production,
            } &&
            // The factory's role only where the business has a factory; no
            // waiter app on the Free plan.
            (k != UserRole.production || factory) &&
            (k != UserRole.waiter || waiters)))
      k,
];

/// One line of a role picker: a built-in kind, or a role the business made.
class RoleChoice {
  const RoleChoice({
    required this.kind,
    required this.name,
    this.roleId,
    this.custom = false,
  });

  final UserRole kind;
  final String name;
  final String? roleId;

  /// Made by the business: the account alone can't carry it, an assignment
  /// must.
  final bool custom;

  /// The role's id, or `kind:<kind>` when only the kind is known.
  String get value => roleId ?? 'kind:${kind.value}';
}

/// The roles to pick from, by their real names. [roles] is what the server
/// lists (someone who may not read roles gets none, and picks by kind).
List<RoleChoice> roleChoicesOf(
  List<UserRole> kinds,
  List<RoleView> roles, {
  required String Function(RoleView) nameOf,
  required String Function(UserRole) kindName,
}) => [
  for (final kind in kinds) ...[
    if (roles.where((r) => r.kind == kind.value && r.isSystem).firstOrNull
        case final r?)
      RoleChoice(kind: kind, name: nameOf(r), roleId: r.id)
    else
      RoleChoice(kind: kind, name: kindName(kind)),
    for (final r in roles)
      if (r.kind == kind.value && !r.isSystem)
        RoleChoice(kind: kind, name: nameOf(r), roleId: r.id, custom: true),
  ],
];

/// The accounts whose real roles have to be asked for one by one: the server
/// didn't send them, and somebody holds a role the business made that works
/// like theirs. Everyone else is exactly their built-in role.
List<String> rolesToAsk(List<UserPublic> accounts, List<RoleView> roles) {
  final kinds = {
    for (final r in roles)
      if (!r.isSystem && r.members > 0) r.kind,
  };
  return [
    for (final a in accounts)
      if (a.roles == null && kinds.contains(a.role.value)) a.id,
  ];
}

// ── credentials ───────────────────────────────────────────────────────────

/// Who can close a till, so whose own till-report setting means something.
bool closesTill(UserRole r) =>
    r == UserRole.teller ||
    r == UserRole.waiter ||
    r == UserRole.branchManager ||
    r == UserRole.orgAdmin;

/// A production person signs in with email and password in Production by
/// Madar: never a PIN, never a till.
bool takesPin(UserRole r) => r != UserRole.production;

/// The server's rule, counted in characters as the server counts them.
bool passwordLongEnough(String p) => p.runes.length >= passwordMinLength;

final RegExp pinPattern = RegExp(r'^\d{6}$');
final RegExp emailPattern = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// The kinds that fit what was ticked: the server wants a PIN for a till role,
/// an email and password for the rest.
List<UserRole> kindsFor(
  List<UserRole> kinds, {
  required bool till,
  required bool dashboard,
}) => [
  for (final k in kinds)
    if (k == UserRole.teller || k == UserRole.waiter || k == UserRole.kitchen
        ? till
        : dashboard && !(till && k == UserRole.production))
      k,
];

/// An owner works everywhere: where is never a question for them.
bool everywhereAlways(String kind) =>
    kind == 'org_admin' || kind == 'super_admin';
