/// The order flow on the till's screens (paid, preparing, ready, handed
/// over): the strip on the Sell screen, the words a unit is shown with, and
/// "hand over all" right after a bill is charged.
///
/// Presentation only. Which orders wait, which are late and what a tap does
/// are the core's answers (`orderFlowUnitsProvider`, madar-shared's
/// `madar-flow`). With the branch's switch off, or nothing waiting, the strip
/// takes no room at all.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// What a unit is called: a counter sale by its number, a round by its table
/// (or bill) and round, an online order by its reference.
String flowUnitTitle(MadarBridge bridge, FlowUnitView u) {
  final ref = (u.displayNumber ?? u.orderRef ?? '').trim();
  return switch (u.kind) {
    'round' => [
      (u.tableLabel ?? ref).trim(),
      if (u.roundNumber case final n?)
        bridge.tr(key: 'flow.round').replaceAll('{n}', '$n'),
    ].where((s) => s.isNotEmpty).join(' · '),
    'online' => ref.isEmpty ? bridge.tr(key: 'flow.online') : ref,
    _ => ref.isEmpty ? bridge.tr(key: 'flow.orders') : '#$ref',
  };
}

/// The unit's step in words ("Preparing", "Ready", "On the way").
String flowStepLabel(MadarBridge bridge, FlowUnitView u) =>
    bridge.tr(key: u.onTheWay ? 'flow.on_the_way' : 'flow.${u.step}');

/// How long it has waited, in whole minutes ("7 min").
String flowWaitLabel(MadarBridge bridge, FlowUnitView u) => bridge
    .tr(key: 'flow.minutes')
    .replaceAll('{count}', '${u.waitedSeconds ~/ 60}');

/// Late is the warning colour; ready is green; preparing is the accent.
MadarTone flowTone(FlowUnitView u) {
  if (u.late_) return MadarTone.warning;
  return switch (u.step) {
    'ready' || 'handed_over' => MadarTone.success,
    'cancelled' || 'closed_at_till_close' => MadarTone.neutral,
    _ => MadarTone.accent,
  };
}

/// The step's glyph: state never rests on colour alone.
MadarGlyph flowGlyph(FlowUnitView u) {
  if (u.late_) return MadarGlyph.alertTriangle;
  if (u.onTheWay) return MadarGlyph.bike;
  return switch (u.step) {
    'ready' => MadarGlyph.checkCircle,
    'handed_over' => MadarGlyph.check,
    _ => MadarGlyph.clock,
  };
}

/// The strip's height when it shows, at the standard text size. Its two
/// lines of text grow with the device's text size and the strip with them
/// ([flowStripHeight]).
const double kFlowStripHeight = 56;

/// The part of [kFlowStripHeight] that is text (two lines) and scales.
const double _flowStripText = 40;

/// The strip's height at this context's text size.
double flowStripHeight(BuildContext context) =>
    kFlowStripHeight -
    _flowStripText +
    MediaQuery.textScalerOf(context).scale(_flowStripText);

/// The orders not yet handed over, as a strip of chips: number or table,
/// customer, step and waiting time; a tap hands one over. Nothing (zero
/// height) while the branch's switch is off or nothing waits.
class FlowStrip extends ConsumerWidget {
  const FlowStrip({this.padding = EdgeInsetsDirectional.zero, super.key});

  /// Around the strip when it shows (the Sell screen's gutter).
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = ref.watch(orderFlowUnitsProvider);
    if (units.isEmpty) return const SizedBox.shrink();
    final bridge = ref.bridge;
    return Padding(
      padding: padding,
      child: Semantics(
        container: true,
        label: bridge.tr(key: 'flow.strip_label'),
        child: SizedBox(
          height: flowStripHeight(context),
          child: ListView.separated(
            key: const ValueKey('flow-strip'),
            scrollDirection: Axis.horizontal,
            itemCount: units.length,
            separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
            itemBuilder: (context, i) => _FlowChip(unit: units[i]),
          ),
        ),
      ),
    );
  }
}

class _FlowChip extends ConsumerWidget {
  const _FlowChip({required this.unit});

  final FlowUnitView unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final tone = flowTone(unit);
    final ink = tone.color(colors);
    final title = flowUnitTitle(bridge, unit);
    final name = (unit.customerName ?? '').trim();
    final step = flowStepLabel(bridge, unit);
    final wait = flowWaitLabel(bridge, unit);
    final late = unit.late_ ? ', ${bridge.tr(key: 'flow.late')}' : '';
    return Semantics(
      button: unit.canHandOver,
      label: [
        title,
        if (name.isNotEmpty) name,
        '$step, $wait$late',
        if (unit.canHandOver) bridge.tr(key: 'flow.hand_over'),
      ].join('. '),
      excludeSemantics: true,
      child: Material(
        color: unit.late_ ? colors.warningBg : colors.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.control),
          side: BorderSide(color: unit.late_ ? colors.warning : colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('flow-chip:${unit.id}'),
          onTap: unit.canHandOver
              ? () => unawaited(handOverFlowUnit(ref, unit))
              : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 120, maxWidth: 220),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                horizontal: Space.md,
                vertical: Space.xs,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: Space.sm,
                children: [
                  MadarGlyphIcon(flowGlyph(unit), color: ink),
                  Flexible(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MadarClippedText(
                          name.isEmpty ? title : '$title · $name',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MadarType.title.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                        MadarClippedText(
                          '$step · $wait',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MadarType.bodySm.copyWith(
                            color: unit.late_
                                ? colors.textPrimary
                                : colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "Hand over all", offered right after a bill is charged while rounds of it
/// still wait to be served: one tap closes every one of them. Nothing when the
/// flow is off or the bill has nothing waiting.
class FlowCloseAllButton extends ConsumerWidget {
  const FlowCloseAllButton({required this.ticketId, super.key});

  /// The bill that was just charged, as this till knows it.
  final String ticketId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Re-read with the list: a round served meanwhile leaves the count.
    ref.watch(orderFlowUnitsProvider);
    final bridge = ref.bridge;
    final List<FlowUnitView> waiting;
    try {
      waiting = bridge.orderFlowOpenOfTicket(ticketId: ticketId);
      // A core that cannot answer has nothing to offer.
      // ignore: avoid_catches_without_on_clauses
    } catch (_) {
      return const SizedBox.shrink();
    }
    final token = waiting.map((u) => u.trackToken).nonNulls.firstOrNull;
    if (waiting.isEmpty || token == null) return const SizedBox.shrink();
    final hint = bridge
        .tr(key: 'flow.close_all_hint')
        .replaceAll('{count}', '${waiting.length}');
    return MadarButton(
      key: const ValueKey('flow-close-all'),
      label: '${bridge.tr(key: 'flow.close_all')} · ${waiting.length}',
      tooltip: hint,
      glyph: MadarGlyph.checkCircle,
      size: MadarButtonSize.compact,
      variant: MadarButtonVariant.secondary,
      onTap: () => unawaited(bridge.orderFlowCloseAll(trackToken: token)),
    );
  }
}
