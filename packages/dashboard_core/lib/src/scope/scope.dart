/// Which org, which branch, which period: the web's scope bar
/// (`components/layout/scope-bar.tsx`, `org-picker.tsx`), its store
/// (`data/stores/app.store.ts`), `data/scope/use-scope.ts` and
/// `use-timezone.ts`.
///
/// - The org: a platform admin picks one (persisted); everyone else's comes
///   with their session.
/// - The branch (or all branches): persisted WITH the org it belongs to, and
///   reset to "all branches" when the org changes, when the session ends, or
///   when the org's branch list comes back without it (a stored branch from
///   another org would otherwise send every scoped request against a branch
///   this org does not have).
/// - The period: a preset (the last one used is remembered; `custom` never
///   is) or a custom range, resolved to day boundaries in the active zone.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show Branch, BranchKind, Org;
import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/format/format.dart';
import 'package:dashboard_core/src/format/tz.dart';
import 'package:dashboard_core/src/gateways/preferences.dart';
import 'package:dashboard_core/src/generated/capabilities.dart';
import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/data/query_cache.dart';
import 'package:dashboard_core/src/providers.dart';
import 'package:dashboard_core/src/scope/period.dart';
import 'package:dashboard_core/src/session/session.dart';
import 'package:dashboard_core/src/shell/router.dart'
    show dashInitialLocationProvider;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The backend's "every branch in my org" id for the
/// `/reports/branches/{branch_id}/…` endpoints (`ALL_BRANCHES_ID`).
const String allBranchesId = '00000000-0000-0000-0000-000000000000';

/// Preference keys.
abstract final class ScopePrefKeys {
  /// A platform admin's picked org: `{"id": …, "logo": …}`.
  static const String org = 'madar.scope.org';

  /// The branch and the org it belongs to: `{"org": …, "branch": …}`.
  static const String branch = 'madar.scope.branch';

  /// The last preset used (`7d`, …).
  static const String preset = 'madar.scope.preset';

  /// The last resolved zone, so a relaunch formats right before data loads.
  static const String timezone = 'madar.scope.tz';
}

// ── The org ───────────────────────────────────────────────────────────────

/// A platform admin's chosen org.
class SelectedOrg {
  const SelectedOrg(this.id, {this.logoUrl});

  final String id;
  final String? logoUrl;
}

class SelectedOrgNotifier extends Notifier<SelectedOrg?> {
  @override
  SelectedOrg? build() {
    final session = ref.watch(currentSessionProvider);
    if (session == null || !session.isPlatform) return null;
    final stored = ref.read(preferencesProvider).getJson(ScopePrefKeys.org);
    if (stored is Map && stored['id'] is String) {
      return SelectedOrg(
        stored['id']! as String,
        logoUrl: stored['logo'] as String?,
      );
    }
    return null;
  }

  /// Picks the org (platform admins). A different org drops the branch.
  Future<void> select(String? orgId, {String? logoUrl}) async {
    final prefs = ref.read(preferencesProvider);
    final changed = state?.id != orgId;
    if (changed) {
      // The branch belongs to the previous org: drop it before anything asks.
      await prefs.setJson(ScopePrefKeys.branch, {'org': orgId, 'branch': null});
    }
    await ref
        .read(sessionGatewayProvider)
        .applyScope(orgId: orgId, branchId: changed ? null : _currentBranch());
    state = orgId == null ? null : SelectedOrg(orgId, logoUrl: logoUrl);
    await prefs.setJson(
      ScopePrefKeys.org,
      orgId == null ? null : {'id': orgId, 'logo': logoUrl},
    );
  }

  String? _currentBranch() {
    final stored = ref.read(preferencesProvider).getJson(ScopePrefKeys.branch);
    return stored is Map ? stored['branch'] as String? : null;
  }
}

final selectedOrgProvider = NotifierProvider<SelectedOrgNotifier, SelectedOrg?>(
  SelectedOrgNotifier.new,
);

/// The org the dashboard is looking at (`useOrgId`): a platform admin's
/// pick, everyone else's own.
final orgIdProvider = Provider<String?>((ref) {
  final session = ref.watch(currentSessionProvider);
  if (session == null) return null;
  return session.isPlatform
      ? ref.watch(selectedOrgProvider)?.id
      : session.user.orgId;
});

// ── Branches and orgs ─────────────────────────────────────────────────────

/// The org's branches (`GET /branches?org_id=`); null without an org.
final branchesProvider = FutureProvider<List<Branch>?>((ref) async {
  // The web's one `/branches` query: its fetch time kept, and refetched when
  // a page opens on it after the stale time, as `orgsProvider`.
  ref.webCache();
  final orgId = ref.watch(orgIdProvider);
  if (orgId == null) return null;
  // `branch.settings_changed` and `resync` refetch it (use-branch-realtime.ts).
  ref.watch(realtimeEpochProvider('/branches'));
  return ref.watch(coreApiProvider).listBranches(orgId);
}, retry: (_, _) => null);

/// Only a branch sells: a warehouse or a factory only holds stock, so pages
/// about selling never offer one as a branch (`lib/selling.ts` `isSelling`).
bool isSelling(Branch b) => b.kind == BranchKind.branch;

/// The path of the page the shell shows; the frame sets it after each
/// navigation (the web's `useLocation().pathname` in the scope bar).
class ShellPathNotifier extends Notifier<String> {
  @override
  String build() => Uri.parse(ref.read(dashInitialLocationProvider)).path;

  // ignore: use_setters_to_change_properties
  void show(String path) => state = path;
}

final shellPathProvider = NotifierProvider<ShellPathNotifier, String>(
  ShellPathNotifier.new,
);

/// Whether a warehouse may be the scope: on Inventory and Factory pages alone.
final warehouseScopeProvider = Provider<bool>(
  (ref) => ref.watch(shellPathProvider.select(_onInventory)),
);

bool _onInventory(String path) =>
    path == '/inventory' ||
    path.startsWith('/inventory/') ||
    path == '/factory' ||
    path.startsWith('/factory/');

/// The active ones, as the branch picker lists them: warehouses only on
/// Inventory pages (`scope-bar.tsx`), selling branches everywhere else.
final activeBranchesProvider = Provider<List<Branch>?>((ref) {
  final all = ref.watch(branchesProvider).value;
  final withWarehouses = ref.watch(warehouseScopeProvider);
  return all
      ?.where((b) => b.isActive && (withWarehouses || isSelling(b)))
      .toList();
});

/// The current org, when this person may read it (`org.settings.read`).
final currentOrgProvider = FutureProvider<Org?>((ref) async {
  final orgId = ref.watch(orgIdProvider);
  final canRead = ref.watch(
    authzProvider.select((a) => a.can(Cap.orgSettingsRead)),
  );
  if (orgId == null || !canRead) return null;
  return ref.watch(coreApiProvider).getOrg(orgId);
}, retry: (_, _) => null);

/// Every org, by name, for a platform admin's org picker (inactive included).
final orgsProvider = FutureProvider<List<Org>>((ref) async {
  // The web's one `/orgs` query: kept, and refetched when a page opens on it
  // after the stale time (the picker and the Organizations page share it).
  ref.webCache();
  final session = ref.watch(currentSessionProvider);
  if (session == null || !session.isPlatform) return const [];
  final orgs = await ref.watch(coreApiProvider).listOrgs();
  // `localeCompare` in spirit: case does not split "acme" from "Bistro".
  return [...orgs]..sort((a, b) {
    final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return c != 0 ? c : a.name.compareTo(b.name);
  });
}, retry: (_, _) => null);

/// The branch of someone who works at one and isn't the owner: every page is
/// about it, so it is the scope, with no picker to show it (the web's `only`).
/// Null for everyone else, and until their rights and branches are known.
final onlyBranchProvider = Provider<String?>((ref) {
  final (ready, every) = ref.watch(
    authzProvider.select((a) => (a.ready, a.platform || a.owner)),
  );
  final open = ref.watch(activeBranchesProvider);
  return ready && !every && open?.length == 1 ? open!.first.id : null;
});

// ── Branch + period ───────────────────────────────────────────────────────

/// The scope's own state; read [currentScopeProvider] for the resolved view.
class ScopeState {
  const ScopeState({this.branchId, this.preset = defaultPreset, this.custom});

  /// The selected branch; null = all branches.
  final String? branchId;

  /// The chosen preset. `custom` only counts while [custom] holds dates.
  final ScopePreset preset;
  final PeriodRange? custom;

  /// The preset in effect: a `custom` without dates falls back to the
  /// default, and says so.
  ScopePreset get effectivePreset =>
      preset == ScopePreset.custom && custom == null ? defaultPreset : preset;

  ScopeState copyWith({
    String? Function()? branchId,
    ScopePreset? preset,
    PeriodRange? Function()? custom,
  }) => ScopeState(
    branchId: branchId != null ? branchId() : this.branchId,
    preset: preset ?? this.preset,
    custom: custom != null ? custom() : this.custom,
  );
}

class ScopeNotifier extends Notifier<ScopeState> {
  PreferencesGateway get _prefs => ref.read(preferencesProvider);

  @override
  ScopeState build() {
    final orgId = ref.watch(orgIdProvider);
    final stored = _prefs.getJson(ScopePrefKeys.branch);
    String? branchId;
    if (stored is Map && stored['org'] == orgId) {
      branchId = stored['branch'] as String?;
    } else if (orgId != null) {
      // Another org's branch (or none recorded): reset to all branches. With
      // no org yet (restoring, signed out, a platform admin who has not
      // picked) nothing is decided and nothing is overwritten.
      unawaited(
        _prefs.setJson(ScopePrefKeys.branch, {'org': orgId, 'branch': null}),
      );
    }
    // The branch list may already be in: a branch not in it goes now.
    final known = ref.read(activeBranchesProvider);
    if (branchId != null &&
        known != null &&
        !known.any((b) => b.id == branchId)) {
      _parkedWarehouse = _activeWarehouse(branchId) ? branchId : null;
      branchId = null;
      unawaited(
        _prefs.setJson(ScopePrefKeys.branch, {'org': orgId, 'branch': null}),
      );
    }
    ref
      ..listen(activeBranchesProvider, (_, next) => _heal(next))
      ..listen(onlyBranchProvider, (_, only) {
        if (only != null && state.branchId != only) unawaited(_set(only));
      });
    if (ref.read(onlyBranchProvider) case final only? when branchId != only) {
      branchId = only;
      unawaited(
        _prefs.setJson(ScopePrefKeys.branch, {'org': orgId, 'branch': only}),
      );
    }
    final preset = ScopePreset.fromWire(_prefs.getString(ScopePrefKeys.preset));
    _syncHeaders(orgId, branchId);
    return ScopeState(
      branchId: branchId,
      // The hand-picked range is not kept, so a stored `custom` restores as
      // the default (`AppLayout`'s restore).
      preset: preset == null || preset == ScopePreset.custom
          ? defaultPreset
          : preset,
    );
  }

  /// A warehouse picked on Inventory, set aside (not forgotten) while other
  /// pages list selling branches; back on Inventory it is the scope again
  /// unless a branch was picked meanwhile (`scope-bar.tsx`).
  String? _parkedWarehouse;

  bool _activeWarehouse(String id) => (ref.read(branchesProvider).value ?? [])
      .any((b) => b.id == id && b.isActive && !isSelling(b));

  /// Self-heal: a branch that is not an active branch of this org goes.
  void _heal(List<Branch>? active) {
    final id = state.branchId;
    if (active == null) return;
    if (id != null && !active.any((b) => b.id == id)) {
      final park = _activeWarehouse(id) ? id : null;
      unawaited(_set(null));
      _parkedWarehouse = park;
    } else if (id == null &&
        _parkedWarehouse != null &&
        ref.read(warehouseScopeProvider)) {
      final parked = _parkedWarehouse!;
      _parkedWarehouse = null;
      if (active.any((b) => b.id == parked)) unawaited(_set(parked));
    }
  }

  void _syncHeaders(String? orgId, String? branchId) {
    final session = ref.read(currentSessionProvider);
    if (session == null) return;
    final role = session.user.role;
    // The header says what the scope bar says. A branch manager or a teller
    // picks only among their own branches (W2WEB-F7), and the server scopes
    // them: their "All branches" is every branch they work at, asked for with
    // the all-branches id, which the
    // server reads as no selection (`header_branch_id` drops the nil id). So
    // the header-scoped reads (the metrics query, Basira) cover the branches
    // the path reports do. Never sign-in's `branch_id`: that is one of their
    // assignments (the server's `LIMIT 1`), not their scope (FDASH-W2-9).
    final scopedByServer = role == 'branch_manager' || role == 'teller';
    final effective = branchId ?? (scopedByServer ? allBranchesId : null);
    unawaited(
      ref
          .read(sessionGatewayProvider)
          .applyScope(orgId: orgId, branchId: effective),
    );
  }

  /// Picks a branch; null = all branches. Picking a branch forgets a parked
  /// warehouse.
  Future<void> setBranch(String? branchId) {
    if (branchId != null) _parkedWarehouse = null;
    return _set(branchId);
  }

  Future<void> _set(String? branchId) async {
    final orgId = ref.read(orgIdProvider);
    _syncHeaders(orgId, branchId);
    state = state.copyWith(branchId: () => branchId);
    await _prefs.setJson(ScopePrefKeys.branch, {
      'org': orgId,
      'branch': branchId,
    });
  }

  /// Picks a named preset (and forgets any custom range).
  Future<void> setPreset(ScopePreset preset) async {
    state = state.copyWith(preset: preset, custom: () => null);
    await _prefs.setString(ScopePrefKeys.preset, preset.wire);
  }

  /// A custom range: UTC ISO instants, as the date picker sends them.
  Future<void> setCustomRange(String from, String to) async {
    state = state.copyWith(
      preset: ScopePreset.custom,
      custom: () => PeriodRange(from, to),
    );
    await _prefs.setString(ScopePrefKeys.preset, ScopePreset.custom.wire);
  }

  /// A custom range of whole calendar days (inclusive) in the active zone.
  Future<void> setCustomDays(DateTime first, DateTime last) {
    // Read through the container: the zone depends on this scope, so a
    // tracked read from here would be a cycle.
    final zone = ref.container.read(activeTimezoneProvider);
    final r = customDaysRange(zone, first, last);
    return setCustomRange(r.from, r.to);
  }
}

final scopeProvider = NotifierProvider<ScopeNotifier, ScopeState>(
  ScopeNotifier.new,
);

/// Whether this person picks a branch (`canPickBranch`): someone who works
/// every branch (one branch or twenty: the organisation is a scope of its
/// own), or anyone who works several. The server answers `GET /branches`
/// with only the caller's own branches, and their "All branches" is all of
/// them (sweep W2WEB-F7, the web's `scope-bar.tsx`).
final canPickBranchProvider = Provider<bool>((ref) {
  final a = ref.watch(authzProvider);
  if (a.platform || a.owner) return true;
  return (ref.watch(activeBranchesProvider)?.length ?? 0) > 1;
});

// ── The zone ──────────────────────────────────────────────────────────────

/// branch -> org -> (for someone who cannot read the org) the first zone
/// among their branches -> [appTimezone] (`resolveTimezone`).
String resolveTimezone({
  String? branchTz,
  String? orgTz,
  List<String?> branchZones = const [],
}) {
  if (branchTz != null && branchTz.isNotEmpty) return branchTz;
  if (orgTz != null && orgTz.isNotEmpty) return orgTz;
  for (final z in branchZones) {
    if (z != null && z.isNotEmpty) return z;
  }
  return appTimezone;
}

/// The zone every date is shown in (`useSyncTimezone`): never the device's.
/// Until the branch/org answers, the zone resolved last time.
final activeTimezoneProvider = Provider<String>((ref) {
  final prefs = ref.watch(preferencesProvider);
  final stored = prefs.getString(ScopePrefKeys.timezone);
  final branchId = ref.watch(scopeProvider.select((s) => s.branchId));
  final branches = ref.watch(branchesProvider).value;
  final canReadOrg = ref.watch(
    authzProvider.select((a) => a.can(Cap.orgSettingsRead)),
  );
  final org = branchId == null && canReadOrg
      ? ref.watch(currentOrgProvider).value
      : null;
  if (branches == null && org == null) {
    return stored != null && isKnownTimezone(stored) ? stored : appTimezone;
  }
  String? branchTz;
  if (branchId != null && branches != null) {
    for (final b in branches) {
      if (b.id == branchId) branchTz = b.timezone;
    }
  }
  final resolved = resolveTimezone(
    branchTz: branchTz,
    orgTz: org?.timezone,
    branchZones: canReadOrg
        ? const []
        : [for (final b in branches ?? const <Branch>[]) b.timezone],
  );
  if (resolved != stored) {
    unawaited(prefs.setString(ScopePrefKeys.timezone, resolved));
  }
  return resolved;
});

// ── The resolved view ────────────────────────────────────────────────────

/// Branch + period, resolved (the web's `Scope`).
class Scope {
  const Scope({
    required this.orgId,
    required this.branchId,
    required this.preset,
    required this.range,
    required this.timezone,
  });

  final String? orgId;

  /// The selected branch; null = all branches.
  final String? branchId;
  final ScopePreset preset;
  final PeriodRange range;
  final String timezone;

  /// The branch id for branch-scoped report endpoints: the branch, or the
  /// all-branches sentinel. Never null.
  String get scopeBranchId => branchId ?? allBranchesId;

  bool get isAllBranches => branchId == null;

  String get from => range.from;
  String get to => range.to;

  /// `hourly` for today/yesterday, else `daily`.
  String get granularity => trendGranularity(preset);

  @override
  bool operator ==(Object other) =>
      other is Scope &&
      other.orgId == orgId &&
      other.branchId == branchId &&
      other.preset == preset &&
      other.range == range &&
      other.timezone == timezone;

  @override
  int get hashCode => Object.hash(orgId, branchId, preset, range, timezone);
}

/// The period in effect, day-bounded in the active zone.
final periodRangeProvider = Provider<PeriodRange>((ref) {
  final s = ref.watch(scopeProvider);
  final tz = ref.watch(activeTimezoneProvider);
  final custom = s.custom;
  if (s.preset == ScopePreset.custom && custom != null) return custom;
  return rangeForPreset(s.effectivePreset, tz, ref.watch(clockProvider)());
});

final currentScopeProvider = Provider<Scope>((ref) {
  final s = ref.watch(scopeProvider);
  return Scope(
    orgId: ref.watch(orgIdProvider),
    branchId: s.branchId,
    preset: s.effectivePreset,
    range: ref.watch(periodRangeProvider),
    timezone: ref.watch(activeTimezoneProvider),
  );
});

/// The formatter for the active language and zone.
final formatProvider = Provider<DashFormat>(
  (ref) => DashFormat(
    lang: ref.watch(localeProvider),
    timezone: ref.watch(activeTimezoneProvider),
    clock: ref.watch(clockProvider),
  ),
);
