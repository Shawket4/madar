/// The order flow on the till's screens (paid, preparing, ready, handed
/// over): the strip on the Sell screen, an order's detail (what it holds,
/// with Hand over), the words a unit is shown with, and "hand over all"
/// right after a bill is charged.
///
/// Presentation only. Which orders wait, which are late and what a tap does
/// are the core's answers (`orderFlowUnitsProvider`, madar-shared's
/// `madar-flow`). With the branch's switch off, or nothing waiting, the strip
/// takes no room at all.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/serve_pick.dart';
import 'package:feature_checkout/src/who_serving_provider.dart';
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
/// customer, step and waiting time. A tap opens the order ([FlowUnitSheet]:
/// its items and Hand over); a long press hands it over at once. Nothing
/// (zero height) while the branch's switch is off or nothing waits.
class FlowStrip extends ConsumerWidget {
  const FlowStrip({this.padding = EdgeInsetsDirectional.zero, super.key});

  /// Around the strip when it shows (the Sell screen's gutter).
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (kEdition) return const SizedBox.shrink();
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
          child: Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: ListView.separated(
                  key: const ValueKey('flow-strip'),
                  scrollDirection: Axis.horizontal,
                  itemCount: units.length,
                  separatorBuilder: (_, _) => const SizedBox(width: Space.sm),
                  itemBuilder: (context, i) => _FlowChip(unit: units[i]),
                ),
              ),
              // More than one waiting: every one of them is one click away,
              // however many the strip's width shows. The strip scrolls too
              // (touch, and the wheel over it with a mouse), but an order
              // past the edge was out of reach on a Windows till worked
              // with a mouse, and out of sight for everyone.
              if (units.length > 1) _FlowAllButton(count: units.length),
            ],
          ),
        ),
      ),
    );
  }
}

/// The strip's last word: how many wait, and the list of all of them.
class _FlowAllButton extends ConsumerWidget {
  const _FlowAllButton({required this.count});

  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final label = bridge
        .tr(key: 'flow.see_all')
        .replaceAll('{count}', '$count');
    return Semantics(
      button: true,
      label: '${bridge.tr(key: 'flow.all_title')}: $count',
      excludeSemantics: true,
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.control),
          side: BorderSide(color: colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('flow-all'),
          onTap: () => unawaited(showFlowAllSheet(context)),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.md,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: Space.xs,
              children: [
                MadarGlyphIcon(MadarGlyph.list, color: colors.textPrimary),
                Text(
                  label,
                  maxLines: 1,
                  style: MadarType.title.copyWith(color: colors.textPrimary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Every order waiting to be handed over, in a sheet.
Future<void> showFlowAllSheet(BuildContext context) => showMadarSheet<void>(
  context,
  size: SheetSize.large,
  maxWidth: Responsive.sheetCompactMaxWidth,
  builder: (_) => const FlowAllSheet(),
);

/// Every order waiting to be handed over: what each is, its step and wait,
/// and Hand over beside it. A tap on one opens it ([FlowUnitSheet]). Follows
/// the list while open: an order handed over leaves it, and with nothing left
/// it says so.
class FlowAllSheet extends ConsumerWidget {
  const FlowAllSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final units = ref.watch(orderFlowUnitsProvider);
    return Column(
      key: const ValueKey('flow-all-sheet'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.xl,
            Space.xl,
            Space.xl,
            Space.md,
          ),
          child: Semantics(
            header: true,
            child: Text(
              '${bridge.tr(key: 'flow.all_title')} · ${units.length}',
              style: MadarType.h3.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ),
        ),
        const MadarHairline(),
        Flexible(
          child: units.isEmpty
              ? Padding(
                  padding: const EdgeInsetsDirectional.all(Space.xl),
                  child: Text(
                    bridge.tr(key: 'flow.empty'),
                    style: MadarType.body.copyWith(color: colors.textSecondary),
                  ),
                )
              : ListView.separated(
                  key: const ValueKey('flow-all-list'),
                  shrinkWrap: true,
                  padding: const EdgeInsetsDirectional.symmetric(
                    vertical: Space.sm,
                  ),
                  itemCount: units.length,
                  separatorBuilder: (_, _) => const MadarHairline(),
                  itemBuilder: (context, i) => _FlowAllRow(unit: units[i]),
                ),
        ),
      ],
    );
  }
}

class _FlowAllRow extends ConsumerWidget {
  const _FlowAllRow({required this.unit});

  final FlowUnitView unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final title = flowUnitTitle(bridge, unit);
    final name = (unit.customerName ?? '').trim();
    final step = flowStepLabel(bridge, unit);
    final late = unit.late_ ? ' · ${bridge.tr(key: 'flow.late')}' : '';
    return InkWell(
      key: ValueKey('flow-all-row:${unit.id}'),
      onTap: () => unawaited(showFlowUnitSheet(context, unit)),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(
          horizontal: Space.xl,
          vertical: Space.sm,
        ),
        child: Row(
          spacing: Space.md,
          children: [
            MadarGlyphIcon(
              flowGlyph(unit),
              color: flowTone(unit).color(colors),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MadarClippedText(
                    name.isEmpty ? title : '$title · $name',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MadarType.title.copyWith(color: colors.textPrimary),
                  ),
                  MadarClippedText(
                    '$step · ${flowWaitLabel(bridge, unit)}$late',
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
            if (unit.canHandOver)
              MadarButton(
                key: ValueKey('flow-all-hand-over:${unit.id}'),
                label: bridge.tr(key: 'flow.hand_over'),
                glyph: MadarGlyph.check,
                size: MadarButtonSize.compact,
                onTap: () => unawaited(
                  handOverOrAsk(context, ref, unit, showFlowUnitSheet),
                ),
              ),
          ],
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
    void open() => unawaited(showFlowUnitSheet(context, unit));
    // Held: handed over at once, with Undo on the toast — or, where the
    // branch asks who served it at the handover, the sheet that asks. Never
    // an online order (it has its own screen); its tap still shows what it
    // holds.
    final handOver = unit.canHandOver
        ? () => unawaited(handOverOrAsk(context, ref, unit, showFlowUnitSheet))
        : null;
    return Semantics(
      button: true,
      label: [title, if (name.isNotEmpty) name, '$step, $wait$late'].join('. '),
      onTap: open,
      onLongPress: handOver,
      onLongPressHint: handOver == null
          ? null
          : bridge.tr(key: 'flow.hand_over'),
      excludeSemantics: true,
      child: Material(
        color: unit.late_ ? colors.warningBg : colors.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(Radii.control),
          side: BorderSide(color: unit.late_ ? colors.warning : colors.border),
        ),
        clipBehavior: Clip.antiAlias,
        // The long press is the chip's own: cut text shows whole in the sheet.
        child: MadarHoldHints.off(
          child: InkWell(
            key: ValueKey('flow-chip:${unit.id}'),
            onTap: open,
            onLongPress: handOver,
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
      ),
    );
  }
}

/// Open an order of the flow over whatever is on screen.
Future<void> showFlowUnitSheet(BuildContext context, FlowUnitView unit) =>
    showMadarSheet<void>(
      context,
      size: SheetSize.hug,
      maxWidth: Responsive.sheetCompactMaxWidth,
      builder: (_) => FlowUnitSheet(unit: unit),
    );

/// One order of the flow: its number (or table and round), who it is for,
/// its step and wait, what it holds, and Hand over.
///
/// It follows the order while it is open (the Orders list's read of it,
/// which carries the items); an order no longer listed shows as it was
/// tapped.
class FlowUnitSheet extends ConsumerWidget {
  const FlowUnitSheet({required this.unit, super.key});

  /// The order as it was when it was tapped.
  final FlowUnitView unit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final u =
        ref
            .watch(orderFlowRecentUnitsProvider)
            .where((x) => x.id == unit.id)
            .firstOrNull ??
        unit;
    final name = (u.customerName ?? '').trim();
    final items = (u.items ?? '').trim();
    final step = flowStepLabel(bridge, u);
    // A branch that asks who served it at the handover: the answer gates
    // Hand over.
    final asks = u.canHandOver && u.needsServePick;
    final pick = asks
        ? ref.watch(handoverServingProvider.select((s) => s.servePick))
        : null;
    return SingleChildScrollView(
      key: ValueKey('flow-unit-sheet:${u.id}'),
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Semantics(
            header: true,
            child: Text(
              name.isEmpty
                  ? flowUnitTitle(bridge, u)
                  : '${flowUnitTitle(bridge, u)} · $name',
              style: MadarType.h3.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: Space.sm,
            runSpacing: Space.xs,
            children: [
              MadarStatusPill(
                MadarStatus(
                  u.late_ ? '$step · ${bridge.tr(key: 'flow.late')}' : step,
                  tone: flowTone(u),
                  glyph: flowGlyph(u),
                ),
              ),
              Text(
                flowWaitLabel(bridge, u),
                style: MadarType.body.copyWith(color: colors.textSecondary),
              ),
            ],
          ),
          if (u.lines.isNotEmpty) ...[
            const MadarHairline(),
            MadarSectionHeader(text: bridge.tr(key: 'queue.col_items')),
            Column(
              key: const ValueKey('flow-unit-items'),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Space.md,
              children: [
                for (final (i, line) in u.lines.indexed)
                  _FlowLineRow(key: ValueKey('flow-unit-line-$i'), line: line),
              ],
            ),
            if ((u.orderNote ?? '').trim().isNotEmpty)
              _FlowNoteRow(
                key: const ValueKey('flow-unit-order-note'),
                label: bridge.tr(key: 'flow.order_note'),
                text: u.orderNote!.trim(),
              ),
          ] else if (items.isNotEmpty) ...[
            const MadarHairline(),
            MadarSectionHeader(text: bridge.tr(key: 'queue.col_items')),
            Text(
              items,
              key: const ValueKey('flow-unit-items'),
              style: MadarType.body.copyWith(color: colors.textPrimary),
            ),
          ],
          if (asks) ...[
            const MadarHairline(),
            ServePickSection(
              lines: () => bridge.serveLinesFlowUnit(unitId: u.id),
              chargerLabel: serveChargerLabel(bridge, u),
            ),
            if (pick == null)
              Text(
                bridge.tr(key: 'flow.pick_first'),
                key: const ValueKey('serve-pick-hint'),
                style: MadarType.label.copyWith(color: colors.textMuted),
              ),
          ],
          if (u.canHandOver)
            MadarButton(
              key: const ValueKey('flow-unit-hand-over'),
              label: bridge.tr(key: 'flow.hand_over'),
              glyph: MadarGlyph.check,
              enabled: !asks || pick != null,
              onTap: () {
                if (asks && pick == null) return;
                unawaited(
                  asks
                      ? sendHandOverPick(ref, u, pick!)
                      : handOverFlowUnit(ref, u),
                );
                MadarSheet.close<void>(context);
              },
            ),
        ],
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
    if (kEdition) return const SizedBox.shrink();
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
    // Rounds named at the handover: one answer for all of them first.
    final asks = waiting.any((u) => u.needsServePick);
    return MadarButton(
      key: const ValueKey('flow-close-all'),
      label: '${bridge.tr(key: 'flow.close_all')} · ${waiting.length}',
      tooltip: hint,
      glyph: MadarGlyph.checkCircle,
      size: MadarButtonSize.compact,
      variant: MadarButtonVariant.secondary,
      onTap: () => unawaited(
        asks
            ? showServePickCloseAllSheet(
                context,
                trackToken: token,
                count: waiting.length,
              )
            : bridge.orderFlowCloseAll(trackToken: token),
      ),
    );
  }
}

/// One line of the handover sheet: `qty×` and the name with its size, then
/// everything that makes it that drink (options, add-ons, the dose) on a
/// secondary line, then the line's own note. Looks like the incoming order's
/// lines so a cook and a teller read the same page.
class _FlowLineRow extends StatelessWidget {
  const _FlowLineRow({required this.line, super.key});

  final FlowLineView line;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final size = (line.sizeLabel ?? '').trim();
    final note = (line.note ?? '').trim();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.sm,
      children: [
        Container(
          padding: const EdgeInsetsDirectional.symmetric(
            horizontal: Space.sm,
            vertical: 3,
          ),
          decoration: BoxDecoration(
            color: colors.accentBg,
            borderRadius: BorderRadius.circular(Radii.xs),
          ),
          child: Text(
            // Left to right in Arabic too: "2×", as the summary and the
            // receipt write it.
            MadarFormat.ltr('${line.qty}×'),
            style: MadarType.bodySm.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.accent,
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Space.xs / 2,
            children: [
              Text(
                size.isEmpty ? line.name : '${line.name} ($size)',
                style: MadarType.body.copyWith(
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
              if (line.details.isNotEmpty)
                Text(
                  line.details.join(' · '),
                  style: MadarType.label.copyWith(
                    fontWeight: FontWeight.w500,
                    color: colors.textSecondary,
                  ),
                ),
              if (note.isNotEmpty) _FlowNoteRow(text: note),
            ],
          ),
        ),
      ],
    );
  }
}

/// A note with its glyph; [label] names the order's own note.
class _FlowNoteRow extends StatelessWidget {
  const _FlowNoteRow({required this.text, this.label, super.key});

  final String text;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Space.xs,
      children: [
        MadarGlyphIcon(
          MadarGlyph.note,
          size: IconSize.sm,
          color: colors.textMuted,
        ),
        Expanded(
          child: Text(
            label == null ? text : '$label: ${MadarFormat.isolate(text)}',
            style: MadarType.label.copyWith(
              fontWeight: FontWeight.w500,
              color: colors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
