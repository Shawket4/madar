/// The rules the sidebar, the command palette and the phone's bottom bar
/// share: which leaves this person sees (`leafVisible` with the org's
/// modules and the set-up checklist), which one is active, and the palette's
/// matching.
library;

import 'package:dashboard_core/src/authz/authz.dart' show Authz;
import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/authz/plan_gate.dart';
import 'package:dashboard_core/src/generated/nav.dart';
import 'package:dashboard_core/src/routes/nav.dart';
import 'package:dashboard_core/src/shell/shell_prefs.dart';
import 'package:design_system/design_system.dart' show foldForSearch;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether a leaf shows for the signed-in person (the web's `visible`):
/// module-tagged leaves stay hidden until the org's modules are known.
final navLeafVisibleProvider = Provider<bool Function(NavLeaf leaf)>((ref) {
  final s = ref.watch(authzStateProvider);
  final modules = s.modules.known ? s.modules.modules : const <String>[];
  final setupIncomplete = s.setupIncomplete;
  final features = ref.watch(planFeaturesProvider);
  return (leaf) => leafVisible(
    leaf,
    s.authz,
    modules: modules,
    setupIncomplete: setupIncomplete,
    features: features,
  );
});

/// What this person may open, in their shop, on its plan: one answer for the
/// sidebar and the command palette (`useVisibleNav`).
class VisibleNav {
  const VisibleNav({
    required this.groups,
    required this.settings,
    required Authz authz,
    required List<String> modules,
    required Set<String>? features,
  }) : _authz = authz,
       _modules = modules,
       _features = features;

  /// The sidebar: the groups with at least one page they may open.
  final List<NavGroup> groups;

  /// The settings panes.
  final List<SettingsNavGroup> settings;

  final Authz _authz;
  final List<String> _modules;
  final Set<String>? _features;

  /// The tabs of a page they may open.
  List<NavTab> tabsOf(NavLeaf leaf) =>
      openTabs(leaf.tabs, _authz, modules: _modules, features: _features);

  bool mayAdd(NavLeaf leaf) =>
      canAdd(leaf, _authz, modules: _modules, features: _features);
}

final visibleNavProvider = Provider<VisibleNav>((ref) {
  final s = ref.watch(authzStateProvider);
  final modules = s.modules.known ? s.modules.modules : const <String>[];
  final features = ref.watch(planFeaturesProvider);
  return VisibleNav(
    groups: visibleNavGroups(ref.watch(navLeafVisibleProvider)),
    settings: visibleSettings(
      s.authz,
      modules,
      features: features,
      plan: ref.watch(planNameProvider),
    ),
    authz: s.authz,
    modules: modules,
    features: features,
  );
});

/// The sidebar's groups for [visible], empty groups dropped.
List<NavGroup> visibleNavGroups(
  bool Function(NavLeaf) visible, [
  List<NavGroup> groups = dashNav,
]) => [
  for (final g in groups)
    if (g.entries.where(visible).toList() case final entries
        when entries.isNotEmpty)
      NavGroup(
        labelKey: g.labelKey,
        fallback: g.fallback,
        bare: g.bare,
        entries: entries,
      ),
];

/// Every leaf destination, so the most specific one wins (`NAV_TARGETS`).
final List<String> navTargets = [
  for (final l in navLeaves())
    if (l.site == null) l.to,
];

/// Whether the leaf at [to] is the active one for [pathname] (`useIsActive`):
/// `/` only on `/`; otherwise [to] or below it, unless a longer leaf owns the
/// path.
bool navActive(String to, String pathname) {
  final path = normalizePath(pathname);
  if (to == '/') return path == '/';
  if (path != to && !path.startsWith('$to/')) return false;
  return !navTargets.any(
    (o) => o.length > to.length && (path == o || path.startsWith('$o/')),
  );
}

/// One group as the sidebar draws it: the rows always shown, the ones behind
/// "N more", and how many it hides. The page on screen always shows; if that
/// leaves one page to fold, it shows too, and there is no button.
({List<NavLeaf> rows, List<NavLeaf> folded, int more}) sidebarSection(
  NavGroup group,
  String path,
) {
  final (:rows, :folded) = foldGroup(group.entries);
  final left = folded.where((l) => !navActive(l.to, path)).length;
  return (rows: rows, folded: folded, more: left > 1 ? left : 0);
}

// ── The phone's bottom bar ────────────────────────────────────────────────

/// One shortcut on the phone's bottom bar.
class BottomShortcut {
  const BottomShortcut({
    required this.id,
    required this.to,
    required this.labelKey,
    required this.fallback,
    required this.icon,
    required this.matches,
  });

  /// `home`, `orders`, `reports`.
  final String id;
  final String to;
  final String labelKey;
  final String fallback;
  final String icon;

  /// Whether a path belongs to this shortcut (it lights up).
  final bool Function(String path) matches;
}

/// Home, Orders and Reports, as this person may open them: Orders only with
/// its leaf visible; Reports to the first report this person sees. Home is
/// always there (a Dawam-only org's home is its team, as on the web).
List<BottomShortcut> bottomShortcuts(bool Function(NavLeaf) visible) {
  final out = <BottomShortcut>[
    BottomShortcut(
      id: 'home',
      to: '/',
      labelKey: 'shell.home',
      fallback: 'Home',
      icon: 'house',
      matches: (p) => normalizePath(p) == '/',
    ),
  ];
  final leaves = navLeaves();
  final orders = leaves.where((l) => l.to == '/orders');
  if (orders.isNotEmpty && visible(orders.first)) {
    out.add(
      BottomShortcut(
        id: 'orders',
        to: '/orders',
        labelKey: orders.first.labelKey,
        fallback: orders.first.fallback,
        icon: orders.first.icon,
        matches: (p) => navActive('/orders', p),
      ),
    );
  }
  final reportsGroup = dashNav.where((g) => g.labelKey == 'nav.reports');
  if (reportsGroup.isNotEmpty) {
    final g = reportsGroup.first;
    final reports = navLeaves([g]);
    final first = reports.where(visible);
    if (first.isNotEmpty) {
      out.add(
        BottomShortcut(
          id: 'reports',
          to: first.first.to,
          labelKey: g.labelKey,
          fallback: g.fallback,
          icon: 'bar-chart-3',
          matches: (p) => reports.any((l) => navActive(l.to, p)),
        ),
      );
    }
  }
  return out;
}

// ── The command palette's matching ───────────────────────────────────────

/// How well [typed] finds a place (`matchPlace`): every word typed has to be
/// there, in the [name] first, then in what the row also answers to ([rest]).
/// 0 = no match. (Letters in any place would find "Sales by table" for
/// "tablets".)
double matchPlace(String name, String rest, String typed) {
  final n = foldForSearch(name);
  final r = foldForSearch(rest);
  final words = foldForSearch(typed).split(' ')..removeWhere((w) => w.isEmpty);
  if (words.isEmpty) return 1;
  if (words.every(n.contains)) return n.startsWith(words.first) ? 1 : 0.8;
  return words.every((w) => n.contains(w) || r.contains(w)) ? 0.4 : 0;
}

/// Opens [leaf]: its page through [go], or Madar's other web app outside this
/// one, a platform admin's chosen shop riding along.
void openLeaf(WidgetRef ref, NavLeaf leaf, void Function(String to) go) {
  final origin = switch (leaf.site) {
    'rewards' => rewardsOrigin,
    'production' => productionOrigin,
    _ => null,
  };
  if (origin == null) return go(leaf.to);
  ref.read(linkOpenerProvider)(ref.read(firstPartyLinkProvider)(origin));
}
