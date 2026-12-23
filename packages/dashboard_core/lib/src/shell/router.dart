/// The dashboard's router (the web's TanStack route tree): sign-in outside
/// the frame, every area's pages inside the frame ([DashShell]), the legacy
/// redirects, and the guards the web runs before a page loads
/// (`requireAuth`, a Dawam-only org's home).
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show Branch;
import 'package:dashboard_core/src/authz/authz.dart' show isProductionOnly;
import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/generated/nav.dart' show settingsNav;
import 'package:dashboard_core/src/memory/list_memory.dart';
import 'package:dashboard_core/src/routes/nav.dart';
import 'package:dashboard_core/src/routes/route.dart';
import 'package:dashboard_core/src/scope/scope.dart';
import 'package:dashboard_core/src/session/session.dart';
import 'package:dashboard_core/src/shell/frame.dart';
import 'package:dashboard_core/src/shell/leave_guard.dart';
import 'package:dashboard_core/src/shell/pages.dart';
import 'package:dashboard_core/src/shell/production_only.dart';
import 'package:dashboard_core/src/shell/sign_in.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashMotion;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// The areas the app is built from (the app and the harness override it).
final dashAreasProvider = Provider<List<DashArea>>((ref) => const []);

/// Where the router starts (the harness opens a page directly).
final dashInitialLocationProvider = Provider<String>((ref) => '/');

/// The one router.
final dashRouterProvider = Provider<GoRouter>((ref) {
  final router = buildDashRouter(
    ref,
    areas: ref.watch(dashAreasProvider),
    initialLocation: ref.read(dashInitialLocationProvider),
  );
  ref.onDispose(router.dispose);
  return router;
});

/// The branch an old "the branch in the top bar" address opens: the picked
/// one, else the shop's only selling one.
String? _branchFor(Ref ref) {
  if (ref.read(scopeProvider).branchId case final picked?) return picked;
  final open = [
    for (final b in ref.read(branchesProvider).value ?? const <Branch>[])
      if (b.isActive && isSelling(b)) b.id,
  ];
  return open.length == 1 ? open.first : null;
}

/// Where an old address lands in this app, or null when it is a live page. An
/// area that still registers the old address keeps it: taking its old route
/// out is what turns the redirect on.
final movedAddressProvider = Provider<Uri? Function(Uri uri)>((ref) {
  final kept = {
    for (final (path, _) in flattenRoutes(ref.watch(dashAreasProvider))) path,
  };
  return (uri) {
    if (resolveLegacyRedirect(uri, kept: kept) == null) return null;
    return resolveLegacyRedirect(uri, branchId: _branchFor(ref));
  };
});

/// The pages opened from a list, which have no nav row of their own: the
/// address and the page (in the nav) it is named after until it lands.
const List<(String, String)> dashRecordPages = [
  ('/customers/:customerId', '/customers'),
  ('/menu/items/:itemId', '/menu/items'),
  ('/offers/combos/:comboId', '/offers'),
  ('/offers/deals/:dealId', '/offers'),
  ('/inventory/ingredients/:ingredientId', '/inventory/ingredients'),
  ('/inventory/purchasing/:orderId', '/inventory/purchasing'),
  ('/inventory/suppliers/:supplierId', '/inventory/purchasing'),
  ('/factory/orders/:orderId', '/factory/orders'),
  ('/people/new', '/people'),
  ('/people/:personId', '/people'),
  ('/branches/:branchId', '/branches'),
];

/// Every address of the nav, the settings rail and [dashRecordPages] that no
/// area answers yet, as a placeholder under its own name. An area registers
/// its page at the address and the placeholder is gone.
List<DashRoute> pendingRoutes(List<DashArea> areas) {
  final served = {for (final (path, _) in flattenRoutes(areas)) path};
  final leaves = navLeaves();
  return [
    for (final l in leaves)
      if (!served.contains(l.to))
        DashRoute(
          path: l.to,
          titleKey: l.labelKey,
          titleFallback: l.fallback,
          platformOnly: l.superAdminOnly,
        ),
    for (final p in settingsNav.expand((g) => g.items))
      if (!served.contains(p.to) && !leaves.any((l) => l.to == p.to))
        DashRoute(
          path: p.to,
          titleKey: p.labelKey,
          titleFallback: p.fallback,
          platformOnly: p.superAdminOnly,
        ),
    for (final (path, of) in dashRecordPages)
      if (!served.contains(path))
        if (leaves.firstWhere((l) => l.to == of) case final l)
          DashRoute(
            path: path,
            titleKey: l.labelKey,
            titleFallback: l.fallback,
          ),
  ];
}

/// The sign-in page's path.
const String signInPath = '/login';

/// Where a person whose only role is Production lands: a page that sends
/// them to Production by Madar (C8). Outside the frame, like sign-in.
const String productionOnlyPath = '/production-only';

/// Whether the session is known yet.
enum SessionStatus { loading, signedOut, signedIn }

/// The redirect for [uri], the way the web decides before a page loads;
/// null = stay. Pure, so it is tested directly.
///
/// 1. A legacy path lands on the page that replaced it (with the query each
///    one keeps).
/// 2. Signed in, `/login` goes on to its `redirect` (else home).
/// 3. Nothing is decided while the session is still being restored.
/// 4. Signed out, every other page goes to `/login?redirect=<where>` (a
///    bare `/login` after the person signed out themselves).
/// 5. A person whose only role is Production ([productionOnly]) is sent to
///    [productionOnlyPath] from every page; nothing else is reachable.
/// 6. A Dawam-only org's home is its team (`/staff/attendance`).
String? dashRedirect({
  required Uri uri,
  required SessionStatus session,
  SignOutReason? signedOutBecause,
  OrgModulesState modules = const OrgModulesState(),
  bool productionOnly = false,
  Uri? Function(Uri uri) moved = resolveLegacyRedirect,
}) {
  final legacy = moved(uri);
  if (legacy != null) return legacy.toString();
  final path = normalizePath(uri.path);
  if (path == signInPath) {
    if (session != SessionStatus.signedIn) return null;
    if (productionOnly) return productionOnlyPath;
    return safeReturnPath(uri.queryParameters['redirect']) ?? '/';
  }
  if (session == SessionStatus.loading) return null;
  if (session == SessionStatus.signedOut) {
    // Signing out on purpose opens a bare sign-in (the web's user menu);
    // an expired or refused session keeps the page to come back to.
    if (signedOutBecause == SignOutReason.requested) return signInPath;
    return Uri(
      path: signInPath,
      queryParameters: {'redirect': uri.toString()},
    ).toString();
  }
  if (productionOnly) {
    return path == productionOnlyPath ? null : productionOnlyPath;
  }
  if (path == productionOnlyPath) return '/';
  if (path == '/' &&
      modules.known &&
      !modules.has('pos') &&
      modules.has('dawam')) {
    return '/staff/attendance';
  }
  return null;
}

/// A `redirect` value that is a page of this app (never another origin, never
/// the sign-in page itself).
String? safeReturnPath(String? value) {
  if (value == null || value.isEmpty) return null;
  if (!value.startsWith('/') || value.startsWith('//')) return null;
  final path = normalizePath(Uri.tryParse(value)?.path ?? '');
  if (path.isEmpty || path == signInPath) return null;
  return value;
}

/// The redirect that keeps a page's URL-held filters ([DashRoute.rememberQuery])
/// through navigation; null = stay. Pure over [memory], so it is tested
/// directly.
///
/// - Opened bare from another page ([from] is elsewhere): the filters it
///   last had come back (its branch-bound ones only in the same branch).
/// - On the page, with the branch changed under it: the branch-bound
///   filters go.
/// - Otherwise the filters shown are remembered (a Clear on the page is
///   remembered as no filter).
String? rememberedQueryRedirect({
  required DashListMemory memory,
  required DashRoute route,
  required Uri uri,
  Uri? from,
}) {
  final keys = route.rememberQuery;
  if (keys.isEmpty) return null;
  final path = normalizePath(uri.path);
  final shown = {
    for (final k in keys)
      if (uri.queryParameters[k] case final v? when v.isNotEmpty) k: v,
  };
  final entering = from == null || normalizePath(from.path) != path;
  final saved = memory.recallQuery(path);
  Uri withQuery(Map<String, String> q) =>
      Uri(path: uri.path, queryParameters: q.isEmpty ? null : q);
  if (entering && shown.isEmpty && saved != null) {
    final restore = {
      for (final e in saved.query.entries)
        if (saved.sameBranch || !route.branchQuery.contains(e.key))
          e.key: e.value,
    };
    if (restore.isNotEmpty) {
      return withQuery({...uri.queryParameters, ...restore}).toString();
    }
  }
  if (!entering && saved != null && !saved.sameBranch) {
    final stale = shown.keys.where(route.branchQuery.contains).toSet();
    if (stale.isNotEmpty) {
      return withQuery({
        for (final e in uri.queryParameters.entries)
          if (!stale.contains(e.key)) e.key: e.value,
      }).toString();
    }
  }
  memory.rememberQuery(path, shown);
  return null;
}

/// Re-runs the redirect when the session or the org's modules change — after the change has settled (a redirect that read
/// providers while Riverpod was still rebuilding them would re-enter them).
class _RouterRefresh extends ChangeNotifier {
  _RouterRefresh(Ref ref) {
    ref
      ..listen(sessionProvider, (_, _) => _soon())
      ..listen(authzProvider.select(isProductionOnly), (_, _) => _soon())
      ..listen(
        orgModulesProvider.select((m) => (m.known, m.modules.join(','))),
        (_, _) => _soon(),
      )
      // A page's branch-bound URL filters go with the branch.
      ..listen(scopeProvider.select((s) => s.branchId), (_, _) => _soon());
  }

  bool _queued = false;
  bool _disposed = false;

  void _soon() {
    if (_queued) return;
    _queued = true;
    scheduleMicrotask(() {
      _queued = false;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The router over [areas]' pages.
GoRouter buildDashRouter(
  Ref ref, {
  required List<DashArea> areas,
  String initialLocation = '/',
  GlobalKey<NavigatorState>? navigatorKey,
}) {
  final refresh = _RouterRefresh(ref);
  ref.onDispose(refresh.dispose);

  SessionStatus status() {
    final s = ref.read(sessionProvider);
    if (s.isLoading && !s.hasValue) return SessionStatus.loading;
    return s.value == null ? SessionStatus.signedOut : SessionStatus.signedIn;
  }

  // A page's "leave?" ([DashLeaveGuard]); signing out never asks.
  FutureOr<bool> leave(BuildContext _, GoRouterState state) =>
      status() == SessionStatus.signedIn
      ? ref.read(dashLeaveGuardsProvider).leave(state.pageKey)
      : true;

  late final GoRouter router;

  // The same page with another tab or branch: its unsaved changes are asked
  // about here ("stay" goes back to where they are); null = go on, at once
  // with nothing to lose.
  FutureOr<String?> stay(Uri to) {
    final at = router.routerDelegate.currentConfiguration;
    if (at.isEmpty || status() != SessionStatus.signedIn) return null;
    final changes = changedUnderPage(
      at.uri,
      to,
      branchId: ref.read(scopeProvider).branchId,
    );
    if (changes == null) return null;
    final here = at.uri.toString();
    final go = ref.read(dashLeaveGuardsProvider).change(changes);
    return go is Future<bool>
        ? go.then((go) => go ? null : here)
        : (go ? null : here);
  }

  // Where the person is (before the navigation being decided).
  String? remember(DashRoute r, GoRouterState state) =>
      status() == SessionStatus.signedIn
      ? rememberedQueryRedirect(
          memory: ref.read(dashListMemoryProvider),
          route: r,
          uri: state.uri,
          from: router.routerDelegate.currentConfiguration.isEmpty
              ? null
              : router.routerDelegate.currentConfiguration.uri,
        )
      : null;

  final pages = [for (final a in areas) ...a.routes, ...pendingRoutes(areas)];
  final framed = <RouteBase>[
    // A page by name (`/people/new`) before one by id (`/people/:personId`).
    for (final byId in const [false, true])
      for (final r in pages)
        if (r.path.contains(':') == byId)
          _goRoute(r, onExit: leave, remember: remember),
  ];

  return router = GoRouter(
    navigatorKey: navigatorKey,
    initialLocation: initialLocation,
    refreshListenable: refresh,
    redirect: (context, state) {
      final to = dashRedirect(
        uri: state.uri,
        session: status(),
        signedOutBecause: ref.read(sessionProvider.notifier).lastSignOutReason,
        modules: ref.read(orgModulesProvider),
        productionOnly: ref.read(authzProvider.select(isProductionOnly)),
        moved: ref.read(movedAddressProvider),
      );
      return to ?? stay(state.uri);
    },
    errorPageBuilder: (context, state) => _fadePage(
      context,
      state,
      DashShell(state: state, child: const DashNotFoundPage()),
    ),
    routes: [
      GoRoute(
        path: signInPath,
        pageBuilder: (context, state) =>
            _fadePage(context, state, const DashSignInPage()),
      ),
      GoRoute(
        path: productionOnlyPath,
        pageBuilder: (context, state) =>
            _fadePage(context, state, const ProductionOnlyPage()),
      ),
      if (framed.isNotEmpty)
        ShellRoute(
          builder: (context, state, child) =>
              DashShell(state: state, child: child),
          routes: framed,
        ),
    ],
  );
}

GoRoute _goRoute(
  DashRoute r, {
  required ExitCallback onExit,
  required String? Function(DashRoute r, GoRouterState state) remember,
}) {
  final redirect = r.redirect;
  return GoRoute(
    path: r.path,
    redirect: redirect == null && r.rememberQuery.isEmpty
        ? null
        : (c, s) => redirect?.call(c, s) ?? remember(r, s),
    onExit: onExit,
    pageBuilder: (context, state) =>
        _fadePage(context, state, DashRouteHost(route: r, state: state)),
    routes: [
      for (final c in r.children)
        _goRoute(c, onExit: onExit, remember: remember),
    ],
  );
}

/// A page that cross-fades with the one it replaces (the web's view
/// transition); instant under reduced motion.
Page<void> _fadePage(BuildContext context, GoRouterState state, Widget child) {
  final d = DashMotion.of(context, DashMotion.base);
  return CustomTransitionPage<void>(
    key: state.pageKey,
    transitionDuration: d,
    reverseTransitionDuration: d,
    transitionsBuilder: (context, animation, _, child) =>
        FadeTransition(opacity: animation, child: child),
    child: child,
  );
}
