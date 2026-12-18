/// The order flow's reads (web `features/order-flow/queries.ts`):
/// - `GET /order-flow/live?branch_id=` (`orderFlowLive`): a branch's orders
///   not yet handed over;
/// - `GET /order-flow/orders/{order_id}` (`orderFlowOrderSteps`): one sale's
///   units with their history.
///
/// Both are keyed like the web's React Query keys (the path and its params)
/// and watch their own path's realtime epoch: an `order_flow.*` event (or a
/// `resync`) makes every `/order-flow…` key stale.
library;

import 'package:dashboard_api/dashboard_api.dart' show FlowLive, FlowOrderSteps;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How often the live view asks again: a wait grows and turns late with the
/// clock, with no event to announce it (the web's `ORDER_FLOW_REFRESH_MS`).
const Duration orderFlowRefresh = Duration(seconds: 15);

/// The live view of one branch.
final orderFlowLiveProvider = FutureProvider.autoDispose
    .family<FlowLive, String>((ref, branchId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/order-flow/live'));
      return ref.watch(apiProvider).orderFlow.orderFlowLive(branchId: branchId);
    });

/// The flow of one sale.
final orderFlowStepsProvider = FutureProvider.autoDispose
    .family<FlowOrderSteps, String>((ref, orderId) {
      ref.webCache();
      ref.watch(realtimeEpochProvider('/order-flow/orders/$orderId'));
      return ref
          .watch(apiProvider)
          .orderFlow
          .orderFlowOrderSteps(orderId: orderId);
    });
