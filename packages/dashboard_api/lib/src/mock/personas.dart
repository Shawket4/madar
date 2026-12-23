/// Who is signed in to the mock: seven people whose capabilities come from the
/// web's registry (`MadarDashboard/src/generated/capabilities.ts`, generated
/// into `mock_capabilities.dart`). Plain strings: this package does not depend
/// on dashboard_core.
library;

import '../generated/mock_capabilities.dart';
import 'seed_ids.dart';

/// The special acts only an owner has (`madar-policy`; `/authz/me` `acts`).
/// dashboard_core's `acts_test.dart` checks them against the generated ones.
const List<String> ownerActs = [
  'stock.rules.edit',
  'hr.holidays.decide',
  'hr.expense_advances.correct',
  'devices.key_check.reset',
  'plan.active_till.choose',
];

/// Read-only access to a few pages: the `limited` persona's capabilities.
const List<String> limitedCapabilities = [
  'branches.read',
  'orders.read',
  'menu.categories.read',
  'menu.items.read',
  'menu.addons.read',
  'customers.view',
  'reports.read',
  'till.read',
];

/// What the Production role holds (C2: `p` in capabilities.toml, 19 keys):
/// the factory's orders, products and BOMs, its stock, transfers, purchase
/// orders and supplier bills; never void, approve, post or sell.
const List<String> productionCapabilities = [
  'branches.read',
  'inventory.items.create',
  'inventory.read',
  'inventory.transfers.create',
  'inventory.transfers.read',
  'inventory.transfers.edit',
  'purchasing.suppliers.read',
  'purchasing.orders.create',
  'purchasing.orders.read',
  'purchasing.orders.edit',
  'purchasing.prices.read',
  'purchasing.bills.read',
  'purchasing.bills.create',
  'production.orders.read',
  'production.orders.create',
  'production.orders.edit',
  'production.orders.complete',
  'production.boms.read',
  'production.boms.edit',
];

enum Persona {
  /// Nour El-Sayed: Sabah Coffee's owner (org admin), every capability, both
  /// modules, every branch.
  owner,

  /// Karim Adel: Zamalek's branch manager with the registry's manager defaults.
  manager,

  /// Hana Mostafa: a Maadi cashier who may only read a few pages.
  limited,

  /// Madar Support: a platform (super) admin, every capability, any org.
  platform,

  /// Yasmin Ghali: owner of Nakhla Bakery, an org with only the Dawam module.
  dawamOnly,

  /// Youssef Samir: Zamalek's evening cashier with the registry's teller
  /// defaults plus `orders.void`, which a teller holds limited: their own
  /// sale, within ten minutes, on an open till.
  voider,

  /// Ziad Amr: a Maadi cashier with [limitedCapabilities] but no
  /// `orders.read`, for the refusals that grant gates.
  noOrders,

  /// Rasha Farouk: Sabah's factory baker. Only role kind Production (the
  /// factory module, Production by Madar), assigned at the Factory location.
  production;

  String get userId => switch (this) {
    owner => SeedIds.owner,
    manager => SeedIds.manager,
    limited => SeedIds.limited,
    platform => SeedIds.platform,
    dawamOnly => SeedIds.dawamOwner,
    voider => SeedIds.user('youssef'),
    noOrders => SeedIds.user('ziad'),
    production => SeedIds.user('rasha'),
  };

  String get displayName => switch (this) {
    owner => 'Nour El-Sayed',
    manager => 'Karim Adel',
    limited => 'Hana Mostafa',
    platform => 'Madar Support',
    dawamOnly => 'Yasmin Ghali',
    voider => 'Youssef Samir',
    noOrders => 'Ziad Amr',
    production => 'Rasha Farouk',
  };

  /// The sign-in email (every persona's password is [password]).
  String get email => switch (this) {
    owner => 'nour@sabah.test',
    manager => 'karim@sabah.test',
    limited => 'hana@sabah.test',
    platform => 'support@madar.test',
    dawamOnly => 'yasmin@nakhla.test',
    voider => 'youssef@sabah.test',
    noOrders => 'ziad@sabah.test',
    production => 'rasha@sabah.test',
  };

  /// Test-only password of every persona.
  static const String password = 'SabahDemo2026!';

  /// The backend `UserRole` wire value.
  String get role => switch (this) {
    owner || dawamOnly => 'org_admin',
    manager => 'branch_manager',
    limited || voider || noOrders => 'teller',
    platform => 'super_admin',
    production => 'production',
  };

  /// The role kinds `/authz/me` reports.
  List<String> get roleKinds => switch (this) {
    owner || dawamOnly || platform => const ['org_admin'],
    manager => const ['branch_manager'],
    limited || voider || noOrders => const ['teller'],
    production => const ['production'],
  };

  bool get isPlatform => this == platform;

  bool get isOwner => this == owner || this == dawamOnly || this == platform;

  /// The persona's org (null for the platform admin, who picks one).
  String? get orgId => switch (this) {
    owner ||
    manager ||
    limited ||
    voider ||
    noOrders ||
    production => SeedIds.sabahOrg,
    dawamOnly => SeedIds.nakhlaOrg,
    platform => null,
  };

  /// The branches this persona is assigned to; null means every branch of
  /// the org.
  List<String>? get branchIds => switch (this) {
    manager => [SeedIds.zamalek],
    limited || noOrders => [SeedIds.maadi],
    voider => [SeedIds.zamalek],
    production => [SeedIds.factory],
    owner || dawamOnly || platform => null,
  };

  /// The user's home branch (`UserPublic.branch_id`).
  String? get homeBranchId => branchIds?.first;

  /// The org's switched-on modules.
  List<String> get modules => switch (this) {
    dawamOnly => const ['dawam'],
    production => const ['pos', 'dawam', 'factory'],
    _ => const ['pos', 'dawam'],
  };

  /// Effective capability keys.
  Set<String> get capabilities =>
      _caps[this] ??= Set.unmodifiable(_compute(this));

  bool can(String capability) =>
      isPlatform || capabilities.contains(capability);

  bool seesBranch(String branchId) =>
      branchIds == null || branchIds!.contains(branchId);

  /// The persona that signs in with [email], if any.
  static Persona? byEmail(String email) {
    final e = email.trim().toLowerCase();
    for (final p in values) {
      if (p.email == e) return p;
    }
    return null;
  }

  /// The persona whose user id is [userId], if any.
  static Persona? byUserId(String userId) {
    for (final p in values) {
      if (p.userId == userId) return p;
    }
    return null;
  }

  /// The mock bearer token of this persona.
  String get token => 'mock.$name.token';

  static final Map<Persona, Set<String>> _caps = {};

  static Iterable<String> _compute(Persona p) => switch (p) {
    owner || dawamOnly => [
      for (final c in mockCapabilities)
        if (!c.key.startsWith('platform.')) c.key,
    ],
    platform => [for (final c in mockCapabilities) c.key],
    manager => [
      for (final c in mockCapabilities)
        if (c.tier != 'legacy' && c.defaults.contains('branch_manager')) c.key,
    ],
    limited => limitedCapabilities,
    voider => [
      for (final c in mockCapabilities)
        if (c.tier != 'legacy' && c.defaults.contains('teller')) c.key,
      'orders.void',
    ],
    noOrders => [
      for (final c in limitedCapabilities)
        if (c != 'orders.read') c,
    ],
    production => productionCapabilities,
  };
}
