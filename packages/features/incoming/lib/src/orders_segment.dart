/// The Queue's Orders segment: every order in the flow (paid, preparing,
/// ready, handed over) at this branch: counter sales, a bill's fired rounds
/// and online orders, oldest first, with what was just handed over still
/// listed so the tap can be undone.
///
/// Presentation only: the list, the late flag and what a tap does are the
/// core's (`orderFlowUnitsProvider`).
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

class OrdersSegment extends ConsumerWidget {
  const OrdersSegment({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = ref.watch(orderFlowRecentUnitsProvider);
    final bridge = ref.bridge;
    final layout = context.madarLayout;
    String t(String key) => bridge.tr(key: key);

    Widget actionFor(FlowUnitView u) {
      if (u.canHandOver) {
        return MadarButton(
          key: ValueKey('flow-hand-over:${u.id}'),
          label: t('flow.hand_over'),
          glyph: MadarGlyph.check,
          size: MadarButtonSize.compact,
          onTap: () =>
              unawaited(handOverOrAsk(context, ref, u, showFlowUnitSheet)),
        );
      }
      if (u.canReopen) {
        return MadarButton(
          key: ValueKey('flow-undo:${u.id}'),
          label: t('flow.undo'),
          glyph: MadarGlyph.undo,
          size: MadarButtonSize.compact,
          variant: MadarButtonVariant.ghost,
          onTap: () => unawaited(reopenFlowUnit(ref, u)),
        );
      }
      return const SizedBox.shrink();
    }

    return Padding(
      padding: EdgeInsetsDirectional.symmetric(horizontal: layout.gutter),
      child: MadarDataTable<FlowUnitView>(
        state: MadarTableState.data(units),
        // A short or empty list still pulls to refresh.
        physics: MadarRefresh.physics,
        rowKey: (u) => u.id,
        empty: MadarEmptyContent(
          title: t('flow.empty'),
          message: t('flow.empty_hint'),
        ),
        columns: [
          MadarColumn(
            id: 'order',
            label: t('flow.col_order'),
            text: (u) => flowUnitTitle(bridge, u),
            emphasis: true,
            flex: 2,
            phone: MadarPhoneRole.title,
          ),
          // What the order holds: the number alone does not say which cups
          // to hand over.
          MadarColumn(
            id: 'items',
            label: t('queue.col_items'),
            text: (u) => u.items ?? '',
            flex: 4,
            phone: MadarPhoneRole.detail,
          ),
          MadarColumn(
            id: 'customer',
            label: t('order.customer'),
            text: (u) => [
              if (u.customerName case final n? when n.trim().isNotEmpty)
                n.trim(),
              if (u.queued) t('flow.queued'),
            ].join(' · '),
            flex: 2,
          ),
          MadarColumn.status(
            id: 'step',
            label: t('flow.col_step'),
            status: (u) => MadarStatus(
              u.late_
                  ? '${flowStepLabel(bridge, u)} · ${t('flow.late')}'
                  : flowStepLabel(bridge, u),
              tone: flowTone(u),
              glyph: flowGlyph(u),
            ),
            width: 190,
          ),
          MadarColumn(
            id: 'waiting',
            label: t('flow.col_waiting'),
            text: (u) => flowWaitLabel(bridge, u),
            mono: true,
            muted: true,
            width: 84,
            priority: 1,
          ),
          MadarColumn(
            id: 'next',
            label: '',
            cell: (context, u) => actionFor(u),
            width: 150,
            align: MadarColumnAlign.end,
            phone: MadarPhoneRole.hidden,
          ),
        ],
        rail: flowTone,
        chevron: false,
        trailing: layout.isPhone ? (context, u) => actionFor(u) : null,
      ),
    );
  }
}
