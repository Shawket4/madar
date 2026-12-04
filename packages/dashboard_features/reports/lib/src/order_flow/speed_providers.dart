/// The order flow's speed report read (web `orderFlowSpeedParams`):
/// `GET /reports/order-flow/speed?from&to&branch_id` (`orderFlowSpeedReport`),
/// in branch-local days; no branch = every branch the person may read.
/// Keyed like the web's React Query key, and stale on any `/reports…`
/// invalidation (a `till.*` event, a `resync`).
library;

import 'package:dashboard_api/dashboard_api.dart' show FlowSpeedReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/report_dates.dart';

/// The read's key: the branch (null = all the person may read) and the
/// branch-local days.
typedef FlowSpeedKey = ({String? branchId, String from, String to});

/// The key for [scope].
FlowSpeedKey flowSpeedKey(DashFormat f, Scope scope) => (
  branchId: scope.branchId,
  from: localDateParam(f, scope.from),
  to: localDateParam(f, scope.to),
);

/// The path the read invalidates under.
const String flowSpeedPath = '/reports/order-flow/speed';

final flowSpeedProvider = FutureProvider.autoDispose
    .family<FlowSpeedReport, FlowSpeedKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(flowSpeedPath));
      return ref
          .watch(apiProvider)
          .reports
          .orderFlowSpeedReport(from: k.from, to: k.to, branchId: k.branchId);
    });
