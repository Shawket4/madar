/// The Pay-outs page's two reads, keyed like the Tills report's (the path
/// and its params), so a branch, period or granularity change asks again:
///
/// - `GET /reports/branches/{scopeBranchId}/payouts?from&to&granularity`
///   (`branchPayouts`): the totals, trend, splits and cash flow;
/// - `GET /reports/branches/{scopeBranchId}/payouts/rows?from&to`
///   (`branchPayoutRows`): the list.
///
/// A realtime `till.*` (or `resync`) invalidates every `/reports…` key, so
/// each read watches its own path's epoch and refetches (REP-ALL-009).
library;

import 'package:dashboard_api/dashboard_api.dart' show PayoutRow, PayoutsReport;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'payouts_lib.dart';

/// The report's key: the scope's branch (or the all-branches sentinel), the
/// day-bounded instants and the trend's period size.
typedef PayoutsKey = ({
  String branchId,
  String from,
  String to,
  String granularity,
});

/// The list's key.
typedef PayoutRowsKey = ({String branchId, String from, String to});

/// The report's key for [scope] at [granularity] (the range's default when
/// null).
PayoutsKey payoutsKey(Scope scope, [String? granularity]) => (
  branchId: scope.scopeBranchId,
  from: scope.from,
  to: scope.to,
  granularity: granularity ?? defaultPayoutGranularity(scope.from, scope.to),
);

/// The list's key for [scope].
PayoutRowsKey payoutRowsKey(Scope scope) =>
    (branchId: scope.scopeBranchId, from: scope.from, to: scope.to);

/// The path the report invalidates under (the list's is below it).
String payoutsPath(String branchId) => '/reports/branches/$branchId/payouts';

final payoutsReportProvider = FutureProvider.autoDispose
    .family<PayoutsReport, PayoutsKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(payoutsPath(k.branchId)));
      return ref
          .watch(apiProvider)
          .reports
          .branchPayouts(
            branchId: k.branchId,
            from: DateTime.parse(k.from),
            to: DateTime.parse(k.to),
            granularity: k.granularity,
          );
    });

final payoutRowsProvider = FutureProvider.autoDispose
    .family<List<PayoutRow>, PayoutRowsKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('${payoutsPath(k.branchId)}/rows'));
      return ref
          .watch(apiProvider)
          .reports
          .branchPayoutRows(
            branchId: k.branchId,
            from: DateTime.parse(k.from),
            to: DateTime.parse(k.to),
          );
    });
