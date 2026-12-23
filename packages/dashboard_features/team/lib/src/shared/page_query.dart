/// A staff page's own state (its tab, its filters, the week on show), held in
/// the address as the web's (`data/scope/use-list-filters.ts`): a link opens
/// the page as it was sent, and the router puts the last ones back when the
/// page is opened bare ([DashRoute.rememberQuery]).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

extension StaffPageQuery on BuildContext {
  /// The open page's query.
  Map<String, String> get pageQuery =>
      GoRouterState.of(this).uri.queryParameters;

  /// Changes the open page's query, replacing the address: a null or empty
  /// value removes its key.
  void setPageQuery(Map<String, String?> patch) {
    final at = GoRouterState.of(this).uri;
    GoRouter.of(this).go(withQuery(at, patch));
  }
}

/// [at] with [patch] applied to its query.
String withQuery(Uri at, Map<String, String?> patch) {
  final q = {...at.queryParameters};
  for (final e in patch.entries) {
    final v = e.value;
    if (v == null || v.isEmpty) {
      q.remove(e.key);
    } else {
      q[e.key] = v;
    }
  }
  return Uri(path: at.path, queryParameters: q.isEmpty ? null : q).toString();
}

/// Refetch on focus (`dawamQuery`, TEAM-ALL-009): back in the app after the
/// tab's reads went stale (30 s) asks again; sooner does nothing.
mixin StaffRefetchOnFocus<W extends ConsumerStatefulWidget>
    on ConsumerState<W> {
  late final AppLifecycleListener _focus;
  DateTime? _loadedAt;

  /// Asks the tab's reads again.
  void refetchStale();

  /// Call from build with the tab's main read: its answers restart the clock.
  void loadedBy(AsyncValue<Object?> read) {
    if (read.hasValue && (_loadedAt == null || !identical(_seen, read.value))) {
      _loadedAt = ref.read(clockProvider)();
      _seen = read.value;
    }
  }

  Object? _seen;

  @override
  void initState() {
    super.initState();
    _focus = AppLifecycleListener(
      onResume: () {
        final at = _loadedAt;
        if (at == null || !mounted) return;
        final now = ref.read(clockProvider)();
        if (now.difference(at) < kQueryStaleTime) return;
        _loadedAt = now;
        refetchStale();
      },
    );
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }
}
