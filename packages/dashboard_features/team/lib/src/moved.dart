/// The staff addresses from before the tabs, in today's words (the web's
/// `routes/_app/staff/*.tsx`): what the link asked for comes along.
library;

import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

/// [path] with the link's own query plus [set] (null removes a key).
String movedTo(Uri from, String path, Map<String, String?> set) {
  final q = {...from.queryParameters};
  set.forEach((k, v) => v == null || v.isEmpty ? q.remove(k) : q[k] = v);
  return Uri(path: path, queryParameters: q.isEmpty ? null : q).toString();
}

/// The Team board is Attendance's first tab.
String? teamBoardMoved(BuildContext context, GoRouterState state) =>
    movedTo(state.uri, '/staff/attendance', {'tab': 'now'});

/// What waited in Approvals waits in Requests > Waiting; the section it was
/// filtered by comes along.
String? approvalsMoved(BuildContext context, GoRouterState state) =>
    movedTo(state.uri, '/staff/requests', {'tab': 'waiting'});

/// Work shifts are Schedule's Shifts tab; the weekly pattern that sat under
/// them is its Usual week.
String? shiftsMoved(BuildContext context, GoRouterState state) =>
    movedTo(state.uri, '/staff/schedule', {'tab': 'shifts'});

/// The rules are a Settings pane; one branch's own (`?for=`) stay open.
String? rulesMoved(BuildContext context, GoRouterState state) =>
    movedTo(state.uri, '/settings/attendance', const {});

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
