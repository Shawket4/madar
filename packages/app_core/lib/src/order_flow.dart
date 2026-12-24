/// The order flow at the till (paid, preparing, ready, handed over): the
/// providers every screen reads and the one tap.
///
/// Nothing is decided here. The core says which units wait, which are late,
/// which can be handed over or undone (madar-shared's `madar-flow`); these
/// re-read it when its tables move and on a slow beat (a wait grows and turns
/// late with the clock, with no write to announce it).
library;

import 'dart:async';

import 'package:app_core/src/app_toast.dart';
import 'package:app_core/src/providers.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// Bumped when the core's `order_flow` table changes: a unit arrived or
/// moved, a sale or round was rung here, a tap was queued or answered.
final orderFlowTickProvider = NotifierProvider<TickNotifier, int>(
  TickNotifier.new,
);

const FlowSettings _flowOff = FlowSettings(
  enabled: false,
  receiptQr: false,
  lateAfterMinutes: 10,
  undoToastSeconds: 6,
);

/// The branch's order-flow settings, re-read when the changefeed moves (they
/// ride the branch settings row). Off when the core cannot answer.
final orderFlowSettingsProvider = Provider<FlowSettings>((ref) {
  if (kEdition) return _flowOff;
  ref
    ..watch(catalogTickProvider)
    ..watch(syncTickProvider);
  final bridge = ref.watch(bridgeProvider);
  try {
    return bridge.orderFlowSettings();
    // A core that cannot answer (signed out, an older test double) is a
    // branch with the flow off: no strip, no list.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return _flowOff;
  }
});

/// How often a shown wait is re-read. Waits are shown in whole minutes.
const Duration kOrderFlowBeat = Duration(seconds: 15);

/// A beat while the flow is on; never created while it is off.
final StreamProvider<int> _orderFlowBeatProvider =
    StreamProvider.autoDispose<int>(
      (ref) => Stream<int>.periodic(kOrderFlowBeat, (i) => i),
    );

List<FlowUnitView> _flowUnits(Ref ref, {required bool includeRecent}) {
  if (kEdition) return const [];
  if (!ref.watch(orderFlowSettingsProvider.select((s) => s.enabled))) {
    return const [];
  }
  ref
    ..watch(orderFlowTickProvider)
    ..watch(deliveryTickProvider)
    ..watch(syncTickProvider)
    ..watch(_orderFlowBeatProvider);
  final bridge = ref.watch(bridgeProvider);
  try {
    return bridge.orderFlowUnits(includeRecent: includeRecent);
    // The same: a core that cannot answer has nothing waiting.
    // ignore: avoid_catches_without_on_clauses
  } catch (_) {
    return const [];
  }
}

/// The branch's orders not yet handed over, oldest first (the Sell screen's
/// strip). Empty while the branch's switch is off. Local rows; no network.
final Provider<List<FlowUnitView>> orderFlowUnitsProvider =
    Provider.autoDispose<List<FlowUnitView>>(
      (ref) => _flowUnits(ref, includeRecent: false),
    );

/// The same, plus what was handed over recently enough to undo (the Queue's
/// Orders list).
final Provider<List<FlowUnitView>> orderFlowRecentUnitsProvider =
    Provider.autoDispose<List<FlowUnitView>>(
      (ref) => _flowUnits(ref, includeRecent: true),
    );

/// Hand [unit] over in one tap, with Undo on the toast for as long as the
/// core says. Queued by the core and shown at once; it never waits on the
/// network.
Future<void> handOverFlowUnit(WidgetRef ref, FlowUnitView unit) async {
  if (kEdition || !unit.canHandOver) return;
  final bridge = ref.read(bridgeProvider);
  final toast = ref.read(appToastProvider.notifier);
  final seconds = ref.read(orderFlowSettingsProvider).undoToastSeconds;
  await bridge.orderFlowHandOver(unitId: unit.id);
  toast.show(
    bridge.tr(key: 'flow.handed_toast'),
    tone: ChipTone.success,
    icon: 'checkmark.circle',
    actionLabel: bridge.tr(key: 'flow.undo'),
    seconds: seconds.toDouble(),
    action: () => unawaited(bridge.orderFlowReopen(unitId: unit.id)),
  );
}

/// Undo a hand over (the Orders list's own Undo, after the toast has gone).
Future<void> reopenFlowUnit(WidgetRef ref, FlowUnitView unit) async {
  if (kEdition || !unit.canReopen) return;
  await ref.read(bridgeProvider).orderFlowReopen(unitId: unit.id);
}
