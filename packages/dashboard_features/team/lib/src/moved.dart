/// Links from before the tabs, in today's words (the web's
/// `attendanceFromOldLink`, `requestsFromOldLink`): one that names a filter
/// and no tab meant the list. Whole addresses that moved are the shell's.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// [path] with the link's own query plus [set] (null removes a key).
String movedTo(Uri from, String path, Map<String, String?> set) {
  final q = {...from.queryParameters};
  set.forEach((k, v) => v == null || v.isEmpty ? q.remove(k) : q[k] = v);
  return Uri(path: path, queryParameters: q.isEmpty ? null : q).toString();
}

/// An attendance link that names a filter and no tab meant the records.
String? attendanceMoved(BuildContext context, GoRouterState state) {
  final q = state.uri.queryParameters;
  final filters = [
    'status',
    'person',
    'q',
  ].any((k) => q[k]?.isNotEmpty ?? false);
  return filters && (q['tab'] ?? '').isEmpty
      ? movedTo(state.uri, '/staff/attendance', {'tab': 'records'})
      : null;
}

/// A Requests link that names a filter and no tab meant the list, now
/// History.
String? requestsMoved(BuildContext context, GoRouterState state) {
  final q = state.uri.queryParameters;
  final filters = ['status', 'kind'].any((k) => q[k]?.isNotEmpty ?? false);
  return filters && (q['tab'] ?? '').isEmpty
      ? movedTo(state.uri, '/staff/requests', {'tab': 'history'})
      : null;
}
