/// Orders in progress (web `features/order-flow/order-flow-page.tsx`): every
/// paid order, fired round and accepted online order of the branch in scope
/// not yet handed over, oldest first. Read-only: the till is where an order
/// is handed over. The list, each step and "late" are the server's; the page
/// asks again on a short beat because a wait grows with the clock.
library;

import 'dart:async';

import 'package:dashboard_api/dashboard_api.dart' show FlowUnit;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'order_flow_providers.dart';
import 'order_flow_words.dart';

class OrderFlowPage extends ConsumerStatefulWidget {
  const OrderFlowPage({super.key});

  /// The route's page (`DashRoute.builder`).
  static Widget route(BuildContext context, GoRouterState state) =>
      const OrderFlowPage();

  /// The route's prefetch: the branch's live view, keyed as the page keys it.
  static void prefetch(DashPrefetcher warm, Scope s) {
    final branch = s.branchId;
    if (branch != null) warm(orderFlowLiveProvider(branch));
  }

  @override
  ConsumerState<OrderFlowPage> createState() => _OrderFlowPageState();
}

class _OrderFlowPageState extends ConsumerState<OrderFlowPage> {
  Timer? _beat;

  @override
  void initState() {
    super.initState();
    // Waits and "late" move with the clock: ask again on a short beat.
    _beat = Timer.periodic(orderFlowRefresh, (_) {
      final branch = ref.read(currentScopeProvider).branchId;
      if (branch != null) ref.invalidate(orderFlowLiveProvider(branch));
    });
  }

  @override
  void dispose() {
    _beat?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final authz = ref.watch(authzProvider);
    final title = t('orderFlow.title');
    if (!authz.ready) {
      final error = authz.error;
      if (error == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsetsDirectional.all(Space.xl),
        child: DashErrorState(
          title: t('shell.accessLoadError'),
          message: errorMessage(error, t),
          retryLabel: t('common.retry'),
          onRetry: () => ref.read(authzProvider.notifier).refresh(),
        ),
      );
    }
    if (!authz.can(Cap.ordersRead)) {
      return Restricted(title: title, who: t('orderFlow.noAccess'));
    }

    final branch = ref.watch(currentScopeProvider).branchId;
    if (branch == null) {
      return DashPageScaffold(
        title: title,
        subtitle: t('orderFlow.subtitleIdle'),
        body: DashEmptyState(
          key: const ValueKey('order-flow-pick-branch'),
          title: t('orderFlow.pickBranch'),
        ),
      );
    }

    final q = ref.watch(orderFlowLiveProvider(branch));
    final live = q.value;
    final error = q.failedFirst ? q.error : null;
    final units = live?.units ?? const <FlowUnit>[];
    final now = live?.now;
    final late = units.where((u) => u.late_).length;

    final Widget body;
    if (live != null && !live.enabled) {
      body = DashEmptyState(
        key: const ValueKey('order-flow-off'),
        title: t('orderFlow.off'),
        description: t('orderFlow.offHint'),
      );
    } else {
      body = DashDataTable<FlowUnit>(
        key: const ValueKey('order-flow-table'),
        rows: units,
        rowKey: (u) => u.id,
        loading: q.awaitingFirst,
        errorMessage: error == null ? null : errorMessage(error, t),
        onRetry: error == null
            ? null
            : () => ref.invalidate(orderFlowLiveProvider(branch)),
        retrying: error != null && q.isLoading,
        pageSize: 50,
        empty: DashEmptyState(
          title: t('orderFlow.empty'),
          description: t('orderFlow.emptyHint'),
        ),
        columns: [
          DashColumn(
            id: 'order',
            label: t('orderFlow.col.order'),
            minWidth: 140,
            phone: DashPhoneRole.title,
            text: (u) => flowUnitTitle(t, u),
          ),
          DashColumn(
            id: 'kind',
            label: t('orderFlow.col.kind'),
            minWidth: 112,
            text: (u) => flowKindLabel(t, u.kind),
          ),
          DashColumn(
            id: 'customer',
            label: t('orderFlow.col.customer'),
            minWidth: 140,
            text: (u) => u.customerName ?? '—',
          ),
          DashColumn(
            id: 'step',
            label: t('orderFlow.col.step'),
            minWidth: 170,
            text: (u) => flowStepWords(t, u),
            cell: (context, u) =>
                DashStatusPill(label: flowStepWords(t, u), tone: flowTone(u)),
          ),
          DashColumn(
            id: 'since',
            label: t('orderFlow.col.since'),
            minWidth: 96,
            text: (u) => f.fmtTime(u.startedAt),
          ),
          DashColumn(
            id: 'waiting',
            label: t('orderFlow.col.waiting'),
            numeric: true,
            minWidth: 96,
            text: (u) => t(
              'orderFlow.minutes',
              args: {
                'n': now == null ? 0 : flowMinutesBetween(u.startedAt, now),
              },
            ),
          ),
        ],
      );
    }

    return DashPageScaffold(
      title: title,
      subtitle: live != null && live.enabled
          ? t(
              'orderFlow.subtitle',
              args: {
                'waiting': units.length,
                'late': late,
                'minutes': live.lateAfterMinutes,
              },
            )
          : t('orderFlow.subtitleIdle'),
      body: body,
    );
  }
}
