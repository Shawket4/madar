/// What the frame draws around and instead of a page: the gates a page sits
/// behind ([DashRouteHost]), the page-not-found page, the crash panel, and
/// the placeholder an area's page shows until its port lands.
library;

import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/authz/gates.dart';
import 'package:dashboard_core/src/i18n/i18n_providers.dart';
import 'package:dashboard_core/src/memory/list_memory.dart';
import 'package:dashboard_core/src/generated/nav.dart' show settingsNav;
import 'package:dashboard_core/src/routes/nav.dart';
import 'package:dashboard_core/src/routes/route.dart';
import 'package:dashboard_core/src/scope/scope.dart' show orgIdProvider;
import 'package:dashboard_core/src/shell/leave_guard.dart' show DashLeavePage;
import 'package:dashboard_core/src/shell/settings_shell.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// The title a route's page carries (for `Restricted` and the placeholder):
/// its own, else the nav's name for the page at [path].
String routeTitle(DashRoute route, Translator t, {String? path}) {
  final key = route.titleKey;
  if (key != null) return t(key, defaultValue: route.titleFallback);
  if (route.titleFallback case final own?) return own;
  for (final l in navLeaves()) {
    if (l.to == path) return t(l.labelKey, defaultValue: l.fallback);
  }
  for (final p in settingsNav.expand((g) => g.items)) {
    if (p.to == path) return t(p.labelKey, defaultValue: p.fallback);
  }
  return '';
}

/// Hosts one page: the module gate (a page of a switched-off module is not
/// reachable by its path), then the page's own gate as the web's pages run
/// it — `Restricted` once the person's permissions are known and lack every
/// capability the page needs (its route's own, else the nav's for its address), nothing while they load, platform-only pages
/// for platform admins only. A set-up-only page is a nav rule: the page
/// itself opens for whoever holds its capabilities (the web's `SetupPage`).
class DashRouteHost extends ConsumerWidget {
  const DashRouteHost({required this.route, required this.state, super.key});

  final DashRoute route;
  final GoRouterState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final path = normalizePath(state.uri.path);
    final title = routeTitle(route, t, path: path);
    final builder = route.builder;
    Widget body = _PageGate(
      route: route,
      path: path,
      title: title,
      child: Builder(
        builder: (context) => builder == null
            ? DashPlaceholderPage(title: title)
            : builder(context, state),
      ),
    );
    if (SettingsShell.covers(path)) {
      body = SettingsShell(path: path, child: body);
    }
    body = ModuleGate(path: state.uri.path, child: body);
    // The page's widgets (its scroll, its tables) keep their state in its
    // location's bucket, so they come back with it (`DashListMemory`);
    // another org starts a fresh one.
    ref.watch(orgIdProvider);
    body = PageStorage(
      bucket: ref.read(dashListMemoryProvider).bucketFor(path),
      child: body,
    );
    return Material(
      color: context.madarColors.bg,
      child: DashLeavePage(pageKey: state.pageKey, child: body),
    );
  }
}

class _PageGate extends ConsumerWidget {
  const _PageGate({
    required this.route,
    required this.path,
    required this.title,
    required this.child,
  });

  final DashRoute route;
  final String path;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final caps = route.caps.isNotEmpty ? route.caps : pageCaps(path);
    if (!route.platformOnly && caps.isEmpty) return child;
    final a = ref.watch(authzProvider);
    if (!a.ready) {
      return a.error == null ? const SizedBox.shrink() : const AuthzLoadError();
    }
    final allowed = route.platformOnly ? a.platform : a.canAny(caps);
    if (allowed) return child;
    final t = ref.watch(tProvider);
    // Madar's own pages keep "managed by Madar"; any other page is the
    // owner's to give.
    return Restricted(
      title: title,
      who: route.platformOnly
          ? null
          : t(route.whoKey ?? 'common.restrictedAsk'),
    );
  }
}

/// A path no page answers (the web's `components/app/not-found.tsx`).
class DashNotFoundPage extends ConsumerWidget {
  const DashNotFoundPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return Material(
      color: context.madarColors.bg,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(Space.xl),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: DashMetrics.proseWide),
            child: DashEmptyState(
              icon: 'compass',
              title: t('notFound.title'),
              description: t('notFound.body'),
              action: DashButton(
                label: t('notFound.home'),
                icon: 'house',
                variant: DashButtonVariant.outline,
                onPressed: () => context.go('/'),
                to: '/',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// An area's page before its port lands: the page's title and a calm word
/// that it is on its way (never an empty frame, never a raw key).
class DashPlaceholderPage extends ConsumerWidget {
  const DashPlaceholderPage({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    return DashPageScaffold(
      title: title,
      body: DashEmptyState(
        icon: 'layers',
        title: t('shell.pendingTitle'),
        description: t('shell.pendingBody'),
      ),
    );
  }
}

/// [ErrorWidget.builder] for the app (set at boot and by the test harness):
/// a widget that fails to build shows [DashCrashPanel] in its place.
Widget dashErrorWidget(FlutterErrorDetails details) =>
    DashCrashPanel(details: details);

/// The crash panel (`app-error-boundary.tsx`): a warning, what happened, and
/// Try again, which builds the page again. It fits whatever space the failed
/// widget had.
class DashCrashPanel extends StatelessWidget {
  const DashCrashPanel({required this.details, super.key});

  final FlutterErrorDetails details;

  @override
  Widget build(BuildContext context) {
    final t = DashI18n.maybeOf(context);
    // Above the app's words and theme: Flutter's own error box.
    if (t == null) return ErrorWidget(details.exception);
    return ClipRect(
      child: Center(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: SizedBox(
            width: DashMetrics.proseWide,
            child: DashEmptyState(
              icon: 'alert-triangle',
              title: t('errors.boundaryTitle'),
              description: t('errors.boundaryDescription'),
              action: DashButton(
                label: t('errors.boundaryRetry'),
                variant: DashButtonVariant.outline,
                // The boundary's reset: the widget that failed (this panel's
                // parent) builds again.
                onPressed: () => context.visitAncestorElements((e) {
                  e.markNeedsBuild();
                  return false;
                }),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
