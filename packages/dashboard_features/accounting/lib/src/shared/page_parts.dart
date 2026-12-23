/// What the accounting pages share about being pages: the values held in the
/// address, and the top bar's period as days.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

const Set<String> _scopeKeys = {'branchId', 'preset', 'from', 'to'};

extension AccountingPageUrl on BuildContext {
  /// The query value [key] of the open page, or null.
  String? pageParam(String key) {
    final v = GoRouterState.of(this).uri.queryParameters[key];
    return v == null || v.isEmpty ? null : v;
  }

  /// Changes the open page's query in place; a null value goes. A filter
  /// starts the list over: `page` goes unless it is what changes.
  void setPageParams(Map<String, String?> changes) {
    final uri = GoRouterState.of(this).uri;
    final q = Map<String, String>.of(uri.queryParameters)..remove('page');
    changes.forEach((k, v) => v == null || v.isEmpty ? q.remove(k) : q[k] = v);
    GoRouter.of(
      this,
    ).go(Uri(path: uri.path, queryParameters: q.isEmpty ? null : q).toString());
  }

  /// [path] with the scope kept and [extra] added.
  String scopedTo(String path, [Map<String, String> extra = const {}]) {
    final now = GoRouterState.of(this).uri;
    final q = {
      for (final e in now.queryParameters.entries)
        if (_scopeKeys.contains(e.key)) e.key: e.value,
      ...extra,
    };
    return Uri(path: path, queryParameters: q.isEmpty ? null : q).toString();
  }
}

/// The top bar's period as calendar days (`YYYY-MM-DD`); `asOf` is its last
/// day, never later than today.
typedef ScopeDays = ({String from, String to, String asOf});

final scopeDaysProvider = Provider<ScopeDays>((ref) {
  final f = ref.watch(formatProvider);
  final range = ref.watch(periodRangeProvider);
  final to = f.businessDate(DateTime.parse(range.to));
  final today = f.businessDate(ref.watch(clockProvider)());
  return (
    from: f.businessDate(DateTime.parse(range.from)),
    to: to,
    asOf: to.compareTo(today) > 0 ? today : to,
  );
});
