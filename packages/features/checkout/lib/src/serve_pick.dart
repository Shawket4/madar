/// "Who's serving?" asked at the handover (owner, 2026-12-09).
///
/// On a branch whose rule is "at the handover" the Charge sheet does not ask
/// for counter sales and bills; each order is named when it is handed over.
/// The handover sheet then shows who can be picked (the same people as at
/// Charge), "Split by item" over what it hands over, and a button for whoever
/// took the money. Hand over stays locked until one of them is chosen.
///
/// Nothing here decides anything: which orders ask
/// ([FlowUnitView.needsServePick]), the lines, the split's view and whether a
/// pick may be sent are the core's answers.
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/src/serve_split_panel.dart';
import 'package:feature_checkout/src/who_serving.dart';
import 'package:feature_checkout/src/who_serving_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Who served what this handover hands over: the people, "Split by item",
/// and "Who charged". Reads and edits [handoverServingProvider].
class ServePickSection extends ConsumerWidget {
  const ServePickSection({
    required this.lines,
    required this.chargerLabel,
    super.key,
  });

  /// What the split lists (read when it opens).
  final List<ServeLine> Function() lines;

  /// The "Who charged" button's words.
  final String chargerLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    String tr(String key) => bridge.tr(key: key);
    final pick = bridge.tellerPick();
    final serving = ref.watch(handoverServingProvider);
    final notifier = ref.read(handoverServingProvider.notifier);
    final currency = bridge.currentSession()?.currencyCode ?? '';
    final view = serving.view;
    String? nameOf(String? id) => id == null
        ? null
        : [
            ...pick.primary,
            ...pick.more,
          ].where((p) => p.userId == id).map((p) => p.name).firstOrNull;
    return Column(
      key: const ValueKey('serve-pick'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.md,
      children: [
        MadarSectionHeader(text: tr('flow.who_served')),
        WhoServing(
          pick: pick,
          picked: serving.charger ? null : serving.picked,
          expanded: serving.showMore,
          split: serving.split,
          units: {
            for (final p in view?.people ?? const <ServePersonView>[])
              p.userId: p.units,
          },
          tr: tr,
          onPick: notifier.pick,
          onToggleMore: notifier.toggleMore,
          onToggleSplit: () => serving.split
              ? notifier.closeSplit()
              : notifier.openSplitOver(lines()),
        ),
        MadarButton(
          key: const ValueKey('serve-pick-charger'),
          label: chargerLabel,
          glyph: serving.charger ? MadarGlyph.checkCircle : MadarGlyph.user,
          size: MadarButtonSize.compact,
          variant: serving.charger
              ? MadarButtonVariant.primary
              : MadarButtonVariant.secondary,
          onTap: notifier.pickCharger,
        ),
        if (serving.split && view != null)
          ServeSplitPanel(
            view: view,
            active: serving.picked,
            activeName: nameOf(serving.picked),
            divided: serving.divided,
            currency: currency,
            tr: tr,
            money: (minor) => bridge.formatMoney(
              minor: minor,
              currency: currency,
              signed: false,
            ),
            onPaint: notifier.paint,
            onRest: notifier.restToActive,
            onToggleDivide: notifier.toggleDivide,
            onUnits: notifier.setUnits,
            onAddActive: notifier.addActiveTo,
            onRemovePerson: notifier.removePerson,
            onTip: notifier.setTipFor,
          ),
      ],
    );
  }
}

/// The "Who charged" words for [u]: a counter sale names who took the money;
/// a round's bill is whoever charges it.
String serveChargerLabel(MadarBridge bridge, FlowUnitView u) {
  final name = (u.chargerName ?? '').trim();
  return name.isEmpty
      ? bridge.tr(key: 'flow.whoever_charges')
      : bridge.tr(key: 'flow.who_charged').replaceAll('{name}', name);
}

/// Hand [unit] over, naming who served it through the handover sheet when
/// its branch asks at the handover; otherwise at once.
Future<void> handOverOrAsk(
  BuildContext context,
  WidgetRef ref,
  FlowUnitView unit,
  Future<void> Function(BuildContext, FlowUnitView) openSheet,
) async {
  if (unit.needsServePick) {
    await openSheet(context, unit);
    return;
  }
  await handOverFlowUnit(ref, unit);
}

/// Send a handover with the sheet's answer, with Undo on the toast as a
/// plain hand over has. A refusal (nobody named, a split not whole) queues
/// nothing and says why on the toast; false then.
Future<bool> sendHandOverPick(
  WidgetRef ref,
  FlowUnitView unit,
  ServePickInput pick,
) async {
  final bridge = ref.read(bridgeProvider);
  final toast = ref.read(appToastProvider.notifier);
  final seconds = ref.read(orderFlowSettingsProvider).undoToastSeconds;
  try {
    await bridge.orderFlowHandOverPick(unitId: unit.id, pick: pick);
  } on MadarError catch (e) {
    // The core's refusal, in its own words.
    toast.show(
      bridge.humanMessage(e),
      tone: ChipTone.danger,
      icon: 'exclamationmark.circle',
    );
    return false;
  }
  toast.show(
    bridge.tr(key: 'flow.handed_toast'),
    tone: ChipTone.success,
    icon: 'checkmark.circle',
    actionLabel: bridge.tr(key: 'flow.undo'),
    seconds: seconds.toDouble(),
    action: () => unawaited(bridge.orderFlowReopen(unitId: unit.id)),
  );
  return true;
}

/// "Hand over all" for a bill whose rounds are named at the handover: one
/// answer for every round still waiting.
Future<void> showServePickCloseAllSheet(
  BuildContext context, {
  required String trackToken,
  required int count,
}) => showMadarSheet<void>(
  context,
  size: SheetSize.hug,
  maxWidth: Responsive.sheetCompactMaxWidth,
  builder: (_) => _CloseAllPickSheet(trackToken: trackToken, count: count),
);

class _CloseAllPickSheet extends ConsumerWidget {
  const _CloseAllPickSheet({required this.trackToken, required this.count});

  final String trackToken;
  final int count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bridge = ref.bridge;
    final colors = context.madarColors;
    final pick = ref.watch(handoverServingProvider.select((s) => s.servePick));
    return SingleChildScrollView(
      key: const ValueKey('serve-pick-close-all-sheet'),
      padding: const EdgeInsetsDirectional.all(Space.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Semantics(
            header: true,
            child: Text(
              bridge
                  .tr(key: 'flow.close_all_hint')
                  .replaceAll('{count}', '$count'),
              style: MadarType.h3.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
              ),
            ),
          ),
          ServePickSection(
            lines: () => bridge.serveLinesFlowBill(trackToken: trackToken),
            chargerLabel: bridge.tr(key: 'flow.whoever_charges'),
          ),
          if (pick == null)
            Text(
              bridge.tr(key: 'flow.pick_first'),
              key: const ValueKey('serve-pick-hint'),
              style: MadarType.label.copyWith(color: colors.textMuted),
            ),
          MadarButton(
            key: const ValueKey('serve-pick-close-all'),
            label: '${bridge.tr(key: 'flow.close_all')} · $count',
            glyph: MadarGlyph.checkCircle,
            enabled: pick != null,
            onTap: () {
              if (pick == null) return;
              unawaited(
                bridge
                    .orderFlowCloseAllPick(trackToken: trackToken, pick: pick)
                    // A refusal leaves the rounds waiting.
                    .catchError((Object _) {}),
              );
              MadarSheet.close<void>(context);
            },
          ),
        ],
      ),
    );
  }
}
