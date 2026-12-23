/// The sidebar, the settings sub-nav, module tagging and the legacy redirects,
/// as data. The VALUES are generated from the web (`tool/gen_dashboard_nav.mjs`
/// -> `lib/src/generated/nav.dart`); this file holds their types and the rules
/// the web applies to them (`leafVisible`, `moduleOfPath`, `visibleSettings`).
library;

import 'package:dashboard_core/src/authz/authz.dart';
import 'package:dashboard_core/src/generated/nav.dart';

/// What opens a page, one of its tabs or a settings pane (`NavGate`): the one
/// rule for the sidebar, the settings rail, the palette and a page's tabs.
class NavGate {
  const NavGate({this.caps, this.module, this.feature});

  /// Visible when the person holds ANY of these. Null = everyone signed in.
  final List<String>? caps;

  /// The org module this belongs to (`pos`, `dawam`, …). Null = every org.
  final String? module;

  /// The plan feature this belongs to (`madar_plan::Feature`). Null = every
  /// plan.
  final String? feature;
}

/// One tab of a page (`?tab=value`), with its own gate (`NavTab`): the page
/// shows while any of its tabs does.
class NavTab extends NavGate {
  const NavTab({
    required this.value,
    required this.labelKey,
    required this.fallback,
    super.caps,
    super.module,
    super.feature,
  });

  final String value;
  final String labelKey;
  final String fallback;
}

/// What someone jumps to a page to add: its own row in the command palette,
/// never in the sidebar. [any] = its ways in.
class NavAdd {
  const NavAdd({
    required this.to,
    required this.labelKey,
    required this.fallback,
    required this.any,
  });

  final String to;
  final String labelKey;
  final String fallback;
  final List<NavGate> any;
}

/// One page in the sidebar (`NavLeaf`).
class NavLeaf extends NavGate {
  const NavLeaf({
    required this.to,
    required this.labelKey,
    required this.fallback,
    required this.icon,
    required this.lucide,
    super.caps,
    super.module,
    super.feature,
    this.tabs = const [],
    this.everyday = false,
    this.words,
    this.add,
    this.site,
    this.superAdminOnly = false,
    this.setup = false,
  });

  final String to;
  final String labelKey;

  /// The web's English fallback for [labelKey].
  final String fallback;

  /// `MadarIcon` catalog name.
  final String icon;

  /// The web's Lucide icon, kebab-case (`armchair`), for a closer glyph later.
  final String lucide;

  /// The page's tabs, when they open to different people or answer to a name
  /// someone would search for. [caps] is then every tab's, together.
  final List<NavTab> tabs;

  /// A shop opens it most days: always in the sidebar. The rest of its group
  /// folds under "N more" ([foldGroup]).
  final bool everyday;

  /// Other words the command palette finds it by: what moved inside it.
  final ({String key, String fallback})? words;
  final NavAdd? add;

  /// Another of Madar's web apps (`rewards`): the row opens it outside this
  /// one; [to] is only its key.
  final String? site;

  /// Platform (super admin) only.
  final bool superAdminOnly;

  /// The set-up checklist (SA-4): shown, to whoever holds [caps], only while
  /// it is incomplete.
  final bool setup;
}

/// A titled section of the sidebar (`NavGroup`).
class NavGroup {
  const NavGroup({
    required this.labelKey,
    required this.fallback,
    required this.entries,
    this.bare = false,
  });

  final String labelKey;
  final String fallback;

  /// One page that needs no heading over it (Home).
  final bool bare;
  final List<NavLeaf> entries;
}

/// One pane under Settings (`SettingsLeaf`).
class SettingsNavLeaf extends NavGate {
  const SettingsNavLeaf({
    required this.to,
    required this.labelKey,
    required this.fallback,
    required this.descKey,
    required this.desc,
    required this.icon,
    required this.lucide,
    super.caps,
    super.module,
    super.feature,
    this.tabs = const [],
    this.allCaps,
    this.superAdminOnly = false,
    this.freeOnly = false,
  });

  final String to;
  final String labelKey;
  final String fallback;
  final String descKey;
  final String desc;
  final String icon;
  final String lucide;

  /// Tabs that open to different people: the pane shows while any does.
  final List<NavTab> tabs;

  /// Visible only when EVERY one is held (`allCaps`; the booking rules need
  /// bookings.edit and delivery.settings.edit, sweep CUST-B8).
  final List<String>? allCaps;
  final bool superAdminOnly;

  /// Listed for a shop on the Free plan only (`freeOnly`).
  final bool freeOnly;
}

/// A titled group of settings panes (`SettingsGroup`).
class SettingsNavGroup {
  const SettingsNavGroup({
    required this.labelKey,
    required this.fallback,
    required this.items,
  });

  final String labelKey;
  final String fallback;
  final List<SettingsNavLeaf> items;
}

/// Which query parameters a legacy redirect carries over.
enum RedirectQuery {
  /// None: the target opens bare.
  none,

  /// Only [LegacyRedirect.keys].
  keys,

  /// Every parameter but [LegacyRedirect.drop].
  all,
}

/// Where a redirect lands.
class RedirectTo {
  const RedirectTo({
    required this.to,
    this.set = const {},
    this.fill = const {},
    this.noBranch,
  });

  /// The page, its parameters as go_router spells them (`/people/:personId`).
  final String to;

  /// Query values it sets itself, whatever the old address had (`tab`).
  final Map<String, String> set;

  /// Where a parameter of [to] comes from when the old address spells it
  /// differently: another path parameter (`memberId`) or, with a `?`, a query
  /// value (`?edit`).
  final Map<String, String> fill;

  /// A page about "the branch in the top bar" is a tab of that branch's own
  /// page now; with none picked, this (the list, to pick one).
  final RedirectTo? noBranch;
}

/// An old address that lands elsewhere when its query says so: `?tab=revenue`
/// (`*` = any value).
class RedirectCase {
  const RedirectCase({required this.when, required this.target});

  final Map<String, String> when;
  final RedirectTo target;
}

/// A web route file that only redirects: an old link or bookmark lands on the
/// page, and the tab, that replaced it.
class LegacyRedirect {
  const LegacyRedirect({
    required this.from,
    required this.target,
    required this.source,
    this.cases = const [],
    this.query = RedirectQuery.none,
    this.keys = const [],
    this.drop = const [],
    this.replace = false,
  });

  /// The old address (`/menu/combos/:comboId`).
  final String from;
  final RedirectTo target;

  /// The first one that fits wins over [target].
  final List<RedirectCase> cases;

  /// The web route file, relative to `src/routes`.
  final String source;
  final RedirectQuery query;
  final List<String> keys;
  final List<String> drop;
  final bool replace;

  /// [path]'s parameters when it is this address, else null.
  Map<String, String>? match(String path) {
    final want = from.split('/');
    final got = path.split('/');
    if (want.length != got.length) return null;
    final params = <String, String>{};
    for (var i = 0; i < want.length; i++) {
      if (want[i].startsWith(':')) {
        params[want[i].substring(1)] = Uri.decodeComponent(got[i]);
      } else if (want[i] != got[i]) {
        return null;
      }
    }
    return params;
  }

  /// The new address for [uri], whose path parameters are [params].
  /// [branchId] is the branch in the top bar (or the shop's only one), for a
  /// link that names none.
  Uri apply(
    Uri uri, {
    Map<String, String> params = const {},
    String? branchId,
  }) {
    final q = uri.queryParametersAll;
    String? value(String k) => switch (q[k]?.firstOrNull) {
      null || '' => null,
      final v => v,
    };
    var hit = target;
    for (final c in cases) {
      if (c.when.entries.every((w) {
        final v = value(w.key);
        return w.value == '*' ? v != null : v == w.value;
      })) {
        hit = c.target;
        break;
      }
    }
    final branch = value('branchId') ?? branchId;
    if (hit.noBranch case final list? when branch == null) hit = list;
    final kept = <String, List<String>>{
      ...switch (query) {
        RedirectQuery.none => const <String, List<String>>{},
        RedirectQuery.all => {
          for (final e in q.entries)
            if (!drop.contains(e.key)) e.key: e.value,
        },
        RedirectQuery.keys => {
          for (final k in keys)
            if (q.containsKey(k)) k: q[k]!,
        },
      },
      for (final e in hit.set.entries) e.key: [e.value],
    };
    final path = hit.to.split('/').map((s) {
      if (!s.startsWith(':')) return s;
      final name = s.substring(1);
      final from = hit.fill[name] ?? name;
      final v = from.startsWith('?')
          ? value(from.substring(1))
          : params[from] ?? (name == 'branchId' ? branch : null);
      return Uri.encodeComponent(v ?? '');
    });
    return Uri(
      path: path.join('/'),
      queryParameters: kept.isEmpty ? null : kept,
    );
  }
}

/// Trailing slashes off (but `/` stays `/`).
String normalizePath(String path) {
  if (path.length <= 1) return path;
  var p = path;
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

/// The legacy redirect for [uri], or null when its path is a live page.
/// [branchId]: see [LegacyRedirect.apply]. [kept]: old addresses an area still
/// answers itself (its page has not moved yet), by their pattern.
Uri? resolveLegacyRedirect(
  Uri uri, {
  String? branchId,
  Set<String> kept = const {},
}) {
  final path = normalizePath(uri.path);
  for (final r in legacyRedirects) {
    if (r.match(path) case final params?) {
      if (kept.contains(r.from)) return null;
      return r.apply(uri, params: params, branchId: branchId);
    }
  }
  return null;
}

/// Every page of [groups], in nav order (`NAV_LEAVES`).
List<NavLeaf> navLeaves([List<NavGroup> groups = dashNav]) => [
  for (final g in groups) ...g.entries,
];

/// The rule (`gateOpen`). Unknown modules and an unknown plan ([features]
/// null) hide nothing.
bool gateOpen(
  NavGate gate,
  Authz authz, {
  List<String>? modules,
  Set<String>? features,
}) {
  final NavGate(:module, :feature, :caps) = gate;
  if (module != null && modules != null && !modules.contains(module)) {
    return false;
  }
  if (feature != null && features != null && !features.contains(feature)) {
    return false;
  }
  return caps == null || authz.canAny(caps);
}

/// A page's own gate and, when it has tabs, at least one of theirs.
bool _pageOpen(
  NavGate page,
  List<NavTab> tabs,
  Authz authz,
  List<String>? modules,
  Set<String>? features,
) {
  if (tabs.isEmpty) {
    return gateOpen(page, authz, modules: modules, features: features);
  }
  return gateOpen(
        NavGate(module: page.module, feature: page.feature),
        authz,
        modules: modules,
        features: features,
      ) &&
      tabs.any((t) => gateOpen(t, authz, modules: modules, features: features));
}

/// The [tabs] this person may open, in order, each once however many ways in
/// it has (`visibleTabs`).
List<NavTab> openTabs(
  List<NavTab> tabs,
  Authz authz, {
  List<String>? modules,
  Set<String>? features,
}) {
  final seen = <String>{};
  return [
    for (final t in tabs)
      if (gateOpen(t, authz, modules: modules, features: features) &&
          seen.add(t.value))
        t,
  ];
}

/// A group's rows for this person: the everyday ones, and the ones behind
/// "N more" (`foldGroup`). [entries] is what they may open. One row alone
/// never folds (the button would take its place), nor does a group with
/// nothing everyday in it: they see it all, in order.
({List<NavLeaf> rows, List<NavLeaf> folded}) foldGroup(List<NavLeaf> entries) {
  final folded = [
    for (final l in entries)
      if (!l.everyday) l,
  ];
  if (folded.length < 2 || folded.length == entries.length) {
    return (rows: entries, folded: const []);
  }
  return (
    rows: [
      for (final l in entries)
        if (l.everyday) l,
    ],
    folded: folded,
  );
}

/// Whether this person may add to a page from the command palette (`canAdd`).
bool canAdd(
  NavLeaf leaf,
  Authz authz, {
  List<String>? modules,
  Set<String>? features,
}) =>
    leaf.add?.any.any(
      (g) => gateOpen(g, authz, modules: modules, features: features),
    ) ??
    false;

/// Whether a nav leaf shows for this person, in an org with these modules on
/// (`leafVisible`). [setupIncomplete] is true only once the set-up checklist
/// is known unfinished.
bool leafVisible(
  NavLeaf leaf,
  Authz authz, {
  List<String>? modules,
  bool setupIncomplete = false,
  Set<String>? features,
}) {
  if (leaf.setup && !setupIncomplete) return false;
  if (leaf.superAdminOnly) return authz.platform;
  return _pageOpen(leaf, leaf.tabs, authz, modules, features);
}

/// The rights the page at exactly [pathname] opens with, any of them
/// (`refusedPage`): empty for Home (it sends people to their first page
/// itself), for a page with no rights of its own, and for one whose tabs
/// belong to different modules or plans (only the page can tell the plan from
/// the person, and it does).
List<String> pageCaps(String pathname) {
  final path = normalizePath(pathname);
  if (path == '/') return const [];
  for (final l in navLeaves()) {
    if (l.to != path) continue;
    if (l.superAdminOnly || (l.tabs.isNotEmpty && l.module == null)) break;
    return l.caps ?? const [];
  }
  for (final p in settingsNav.expand((g) => g.items)) {
    if (p.to != path) continue;
    if (p.superAdminOnly || p.tabs.isNotEmpty) break;
    return p.caps ?? const [];
  }
  return const [];
}

/// Path prefix -> module: every module-tagged leaf except `/` (the home
/// redirect routes a Dawam-only org itself), then the extra routes.
final List<(String, String)> moduleRoutes = [
  for (final l in navLeaves())
    if (l.module != null && l.to != '/' && l.site == null) (l.to, l.module!),
  ...extraModuleRoutes,
];

/// The value of the longest tagged prefix of a path, on a segment boundary.
String? _longestMatch(List<(String, String)> routes, String pathname) {
  final path = normalizePath(pathname);
  (String, String)? best;
  for (final r in routes) {
    if (path == r.$1 || path.startsWith('${r.$1}/')) {
      if (best == null || r.$1.length > best.$1.length) best = r;
    }
  }
  return best?.$2;
}

/// The module a path belongs to (`moduleOfPath`): `/inventory/payables` is
/// payables while the rest of `/inventory` is POS. Null = every org, or a
/// page whose tabs belong to different modules (it shows only the ones that
/// are on).
String? moduleOfPath(String pathname) => _longestMatch(moduleRoutes, pathname);

/// Path prefix -> plan feature (`FEATURE_ROUTES`), as [moduleRoutes].
final List<(String, String)> featureRoutes = [
  for (final l in navLeaves())
    if (l.feature != null && l.to != '/' && l.site == null) (l.to, l.feature!),
  ...extraFeatureRoutes,
];

/// The plan feature a path needs (`featureOfPath`). Null = on every plan.
String? featureOfPath(String pathname) =>
    _longestMatch(featureRoutes, pathname);

/// The settings panes this person may see, in an org with these modules on
/// (`visibleSettings`). Until the modules are known, pass an empty list:
/// none of the module panes shows. [features] is the plan's (null = unknown =
/// every pane): a pane of a feature the plan lacks is not listed. [plan] is
/// its name (`free`, `paid`); null = unknown = Paid.
List<SettingsNavGroup> visibleSettings(
  Authz authz,
  List<String> modules, {
  Set<String>? features,
  String? plan,
}) => [
  for (final g in settingsNav)
    if (_visibleItems(g, authz, modules, features, plan) case final items
        when items.isNotEmpty)
      SettingsNavGroup(
        labelKey: g.labelKey,
        fallback: g.fallback,
        items: items,
      ),
];

List<SettingsNavLeaf> _visibleItems(
  SettingsNavGroup g,
  Authz authz,
  List<String> modules,
  Set<String>? features,
  String? plan,
) => [
  for (final i in g.items)
    if (_settingVisible(i, authz, modules, features, plan)) i,
];

bool _settingVisible(
  SettingsNavLeaf i,
  Authz authz,
  List<String> modules,
  Set<String>? features,
  String? plan,
) {
  if (i.freeOnly && plan != 'free') return false;
  // Until the modules are known the caller passes an empty list.
  if (i.superAdminOnly) return authz.platform;
  final all = i.allCaps;
  if (all != null && !all.every(authz.can)) return false;
  return _pageOpen(i, i.tabs, authz, modules, features);
}
