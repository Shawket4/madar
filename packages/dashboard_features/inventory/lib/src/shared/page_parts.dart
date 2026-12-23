/// What the stock pages share about being pages: a tab's parts (one frame,
/// whichever tab is open), the tab and the asks a link carries in the URL,
/// and opening a record's own page with its way back.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// What one tab puts in its page (the web's `TabParts`). The page owns the
/// frame; a tab only says what goes in it.
@immutable
class TabParts {
  const TabParts({
    required this.child,
    this.exportButton,
    this.primary,
    this.more = const [],
    this.search,
    this.filters = const [],
    this.figures,
  });

  final Widget child;
  final Widget? exportButton;
  final Widget? primary;
  final List<DashAct> more;
  final DashSearch? search;
  final List<Widget> filters;
  final Widget? figures;
}

/// The page's frame around a tab's [TabParts].
typedef TabFrame = Widget Function(TabParts parts);

/// The query keys of the top bar's scope: links between pages keep them.
const Set<String> _scopeKeys = {'branchId', 'preset', 'from', 'to'};

/// The page's address as its state: the open tab, a link's one-time ask.
extension StockPageUrl on BuildContext {
  /// The query value [key] of the open page, or null.
  String? pageParam(String key) {
    final v = GoRouterState.of(this).uri.queryParameters[key];
    return v == null || v.isEmpty ? null : v;
  }

  /// Changes the open page's query in place; a null value goes.
  void setPageParams(Map<String, String?> changes) {
    final uri = GoRouterState.of(this).uri;
    final q = Map<String, String>.of(uri.queryParameters);
    changes.forEach((k, v) => v == null ? q.remove(k) : q[k] = v);
    GoRouter.of(this).go(
      Uri(path: uri.path, queryParameters: q.isEmpty ? null : q).toString(),
    );
  }

  /// [path] with the scope kept and [extra] added (the web's `keepScopeWith`).
  String scopedTo(String path, [Map<String, String> extra = const {}]) {
    final now = GoRouter.of(this).routerDelegate.currentConfiguration.uri;
    final q = {
      for (final e in now.queryParameters.entries)
        if (_scopeKeys.contains(e.key)) e.key: e.value,
      ...extra,
    };
    return Uri(path: path, queryParameters: q.isEmpty ? null : q).toString();
  }
}

extension StockRecordLinks on WidgetRef {
  /// Opens a record's page ([path]); its Back returns here.
  void openRecord(
    BuildContext context,
    String path, [
    Map<String, String> extra = const {},
  ]) {
    final to = context.scopedTo(path, extra);
    dashOpenedFrom(context, to);
    GoRouter.of(context).go(to);
  }
}

String orderPath(String id) => '/inventory/purchasing/$id';
String supplierPath(String id) => '/inventory/suppliers/$id';
String ingredientPath(String id) => '/inventory/ingredients/$id';

/// Is what was typed in any of [texts]? Nothing typed matches everything.
bool matchesText(String typed, Iterable<String?> texts) {
  final wanted = typed.trim().toLowerCase();
  return wanted.isEmpty ||
      texts.any((t) => t != null && t.toLowerCase().contains(wanted));
}

/// The top bar's period as calendar days (`YYYY-MM-DD`), for the reads that
/// take dates; `asOf` is its last day, never later than today.
typedef ScopeDays = ({String from, String to, String asOf, String today});

final scopeDaysProvider = Provider<ScopeDays>((ref) {
  final f = ref.watch(formatProvider);
  final range = ref.watch(periodRangeProvider);
  final from = f.businessDate(DateTime.parse(range.from));
  final to = f.businessDate(DateTime.parse(range.to));
  final today = f.businessDate(ref.watch(clockProvider)());
  return (
    from: from,
    to: to,
    asOf: to.compareTo(today) > 0 ? today : to,
    today: today,
  );
});
