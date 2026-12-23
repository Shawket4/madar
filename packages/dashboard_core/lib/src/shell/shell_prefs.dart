/// The frame's per-device choices: the theme (`madar.theme`, the web's
/// `lib/theme.ts`), whether the sidebar is folded to icons (the web's
/// `sidebarCollapsed`), and the door out to the browser (legal links).
library;

import 'package:dashboard_core/src/gateways/preferences.dart';
import 'package:dashboard_core/src/scope/scope.dart' show selectedOrgProvider;
import 'package:dashboard_core/src/session/session.dart'
    show currentSessionProvider;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// `light` / `dark` / `system`, as the web stores it.
enum ThemePref {
  light,
  dark,
  system;

  static ThemePref? fromWire(String? v) {
    for (final p in values) {
      if (p.name == v) return p;
    }
    return null;
  }

  /// The i18n key of its label (`theme.light`).
  String get labelKey => 'theme.$name';

  String get fallback => switch (this) {
    light => 'Light',
    dark => 'Dark',
    system => 'System',
  };

  /// The web's Lucide glyph (Sun / Moon / Monitor).
  String get icon => switch (this) {
    light => 'sun',
    dark => 'moon',
    system => 'monitor',
  };

  ThemeMode get mode => switch (this) {
    light => ThemeMode.light,
    dark => ThemeMode.dark,
    system => ThemeMode.system,
  };
}

/// The web's `STORAGE_KEY`.
const String themePrefKey = 'madar.theme';

/// Whether the wide sidebar is folded to its icon rail.
const String sidebarPrefKey = 'madar.sidebar.collapsed';

/// The theme choice; the web defaults to following the system.
class ThemePrefNotifier extends Notifier<ThemePref> {
  @override
  ThemePref build() =>
      ThemePref.fromWire(
        ref.watch(preferencesProvider).getString(themePrefKey),
      ) ??
      ThemePref.system;

  Future<void> set(ThemePref pref) async {
    state = pref;
    await ref.read(preferencesProvider).setString(themePrefKey, pref.name);
  }
}

final themePrefProvider = NotifierProvider<ThemePrefNotifier, ThemePref>(
  ThemePrefNotifier.new,
);

class SidebarCollapsedNotifier extends Notifier<bool> {
  @override
  bool build() =>
      ref.watch(preferencesProvider).getString(sidebarPrefKey) == 'true';

  Future<void> toggle() => set(!state);

  Future<void> set(bool collapsed) async {
    state = collapsed;
    await ref
        .read(preferencesProvider)
        .setString(sidebarPrefKey, collapsed ? 'true' : null);
  }
}

final sidebarCollapsedProvider =
    NotifierProvider<SidebarCollapsedNotifier, bool>(
      SidebarCollapsedNotifier.new,
    );

/// The sidebar groups opened with "N more" on this device, by label key (the
/// web's `madar.nav.open`).
const String navOpenPrefKey = 'madar.nav.open';

class NavOpenNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() {
    final kept = ref.watch(preferencesProvider).getJson(navOpenPrefKey);
    return kept is List ? kept.whereType<String>().toSet() : const {};
  }

  Future<void> toggle(String group) async {
    state = state.contains(group)
        ? ({...state}..remove(group))
        : {...state, group};
    await ref
        .read(preferencesProvider)
        .setJson(navOpenPrefKey, state.toList()..sort());
  }
}

final navOpenProvider = NotifierProvider<NavOpenNotifier, Set<String>>(
  NavOpenNotifier.new,
);

/// Opens a web address outside the app (the legal documents). The app
/// overrides it with the platform's browser; tests record.
final linkOpenerProvider = Provider<Future<void> Function(Uri uri)>(
  (ref) => (_) async {},
);

/// The web dashboard's origin, where the free sign-up lives (`/signup`).
/// Staging overrides it with `--dart-define=MADAR_DASHBOARD_URL=…`.
const String dashboardOrigin = String.fromEnvironment(
  'MADAR_DASHBOARD_URL',
  defaultValue: 'https://madar-pos.cloud',
);

/// Production by Madar, the factory team's own web app (C7). Staging
/// overrides it with `--dart-define=MADAR_PRODUCTION_URL=…`.
const String productionOrigin = String.fromEnvironment(
  'MADAR_PRODUCTION_URL',
  defaultValue: 'https://production.madar-pos.cloud',
);

/// Rewards by Madar, the loyalty app. Staging overrides it with
/// `--dart-define=MADAR_REWARDS_URL=…`.
const String rewardsOrigin = String.fromEnvironment(
  'MADAR_REWARDS_URL',
  defaultValue: 'https://rewards.madar-pos.cloud',
);

/// A link to one of Madar's own web apps (the web's `rewardsHref` /
/// `productionHref`): [origin] + [path]; a platform admin's chosen org
/// ([platformOrgId], null for everyone else) rides along as `?org=<id>`.
Uri firstPartyAppUri(
  String origin, {
  String path = '/',
  String? platformOrgId,
}) {
  final base = Uri.parse(origin);
  final joined = path.startsWith('/') ? path : '/$path';
  return base.replace(
    path: joined,
    queryParameters: platformOrgId == null || platformOrgId.isEmpty
        ? null
        : {'org': platformOrgId},
  );
}

/// [firstPartyAppUri] for the signed-in person: only a platform admin's
/// picked org is carried.
final firstPartyLinkProvider = Provider<Uri Function(String, {String path})>((
  ref,
) {
  final platform = ref.watch(
    currentSessionProvider.select((s) => s?.isPlatform ?? false),
  );
  final org = platform ? ref.watch(selectedOrgProvider)?.id : null;
  return (origin, {path = '/'}) =>
      firstPartyAppUri(origin, path: path, platformOrgId: org);
});

/// "No account? Sign up free" opens this. No prices in the app.
final Uri dashboardSignupUri = Uri.parse('$dashboardOrigin/signup');

/// Madar POS's own site, where "Powered by Madar" leads (the web's
/// `madarSiteHref`): straight to the page's language, tagged so the site's
/// analytics can tell who sent the visitor.
Uri madarSiteHref(String lang, String source, String campaign) =>
    Uri.https('get.madar-pos.cloud', lang.startsWith('ar') ? '/ar/' : '/en/', {
      'utm_source': source.isEmpty ? 'madar' : source,
      'utm_medium': 'powered_by',
      'utm_campaign': campaign,
    });

/// The public legal documents (`src/config/legal.ts`).
abstract final class LegalUrls {
  static const String base = 'https://legal.madar-pos.cloud';
  static final Uri privacy = Uri.parse('$base/privacy-policy.html');
  static final Uri terms = Uri.parse('$base/terms-of-service.html');
}
