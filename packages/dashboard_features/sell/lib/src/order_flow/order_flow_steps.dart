/// The order flow of one sale, on its detail (web
/// `features/order-flow/order-flow-steps.tsx`): each unit (the sale itself,
/// or every fired round of its bill) with its step, and the history of what
/// moved it: when, who tapped, from where. Nothing when the sale never
/// entered the flow. Read-only; the fold is the server's.
library;

import 'package:dashboard_api/dashboard_api.dart' show FlowUnitSteps;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'order_flow_providers.dart';
import 'order_flow_words.dart';

class OrderFlowSteps extends ConsumerWidget {
  const OrderFlowSteps({required this.orderId, super.key});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units =
        ref.watch(orderFlowStepsProvider(orderId)).value?.units ??
        const <FlowUnitSteps>[];
    if (units.isEmpty) return const SizedBox.shrink();
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return DashCard(
      key: const ValueKey('order-sheet-flow'),
      padding: const EdgeInsets.all(Space.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Text(
            t('orderFlow.steps.title'),
            style: MadarType.title.copyWith(color: c.textPrimary),
          ),
          for (final u in units) _UnitSteps(steps: u, many: units.length > 1),
        ],
      ),
    );
  }
}

class _Line {
  const _Line(this.label, this.at, {this.by, this.muted = false});

  final String label;
  final DateTime at;
  final String? by;

  /// Kept in the record, changed nothing (a second tap, a close that found
  /// nothing open).
  final bool muted;
}

class _UnitSteps extends ConsumerWidget {
  const _UnitSteps({required this.steps, required this.many});

  final FlowUnitSteps steps;
  final bool many;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final f = ref.watch(formatProvider);
    final c = context.madarColors;
    final unit = steps.unit;
    final history = steps.history;
    // The start is not an event: the payment, the fire or the acceptance.
    final started = switch (unit.kind) {
      'round' => t('orderFlow.steps.fired'),
      'online' => t('orderFlow.steps.accepted'),
      _ => t('orderFlow.steps.paid'),
    };
    final lines = <_Line>[
      _Line(started, unit.startedAt),
      for (final h in history)
        _Line(
          h.applied
              ? flowActionLabel(t, h.action)
              : '${flowActionLabel(t, h.action)} '
                    '(${t('orderFlow.steps.noEffect')})',
          h.at,
          by: [
            if (h.byName case final n? when n.isNotEmpty) n,
            flowSourceLabel(t, h.source),
          ].join(' · '),
          muted: !h.applied,
        ),
      // An online order has no events: its own step times are the history.
      if (history.isEmpty && unit.readyAt != null)
        _Line(flowActionLabel(t, 'ready'), unit.readyAt!),
      if (history.isEmpty && unit.doneAt != null)
        _Line(
          flowStepLabel(t, step: unit.step, onTheWay: unit.onTheWay),
          unit.doneAt!,
          by: unit.doneByName,
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Row(
          spacing: Space.sm,
          children: [
            Expanded(
              child: many
                  ? Text(
                      flowUnitTitle(t, unit),
                      style: MadarType.body.copyWith(
                        color: c.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            DashStatusPill(
              label: flowStepWords(t, unit),
              tone: flowTone(unit),
              small: true,
            ),
          ],
        ),
        for (final line in lines)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.sm,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 2),
                child: MadarGlyphIcon(
                  line.muted ? MadarGlyph.hollow : MadarGlyph.checkCircle,
                  size: IconSize.sm,
                  color: line.muted ? c.textMuted : c.accent,
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      line.label,
                      style: MadarType.body.copyWith(
                        color: line.muted ? c.textSecondary : c.textPrimary,
                      ),
                    ),
                    Text(
                      [
                        dashFigure(f.fmtDateTimeFull(line.at)),
                        if (line.by case final by? when by.isNotEmpty) by,
                      ].join(' · '),
                      style: MadarType.bodySm.copyWith(color: c.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}
