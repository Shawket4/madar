/// A page's own state (its open tab, the record its dialog edits), held in
/// the address as the web's (`data/scope/use-list-filters.ts`): a link opens
/// the page as it was sent.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

extension SetupPageQuery on BuildContext {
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
