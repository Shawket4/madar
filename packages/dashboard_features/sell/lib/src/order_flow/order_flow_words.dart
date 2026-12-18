/// How a unit of the order flow is worded (web `features/order-flow/labels.ts`).
/// Presentation only: its step, whether it is late and its times are the
/// server's (madar-shared's `madar-flow`).
library;

import 'package:dashboard_api/dashboard_api.dart' show FlowUnit;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';

/// A counter sale by its number, a round by its table and round, an online
/// order by its reference.
String flowUnitTitle(Translator t, FlowUnit u) {
  final ref = (u.orderRef ?? '').trim();
  switch (u.kind) {
    case 'round':
      final where = (u.tableLabel ?? ref).trim();
      final round = u.roundNumber == null
          ? ''
          : t('orderFlow.round', args: {'n': u.roundNumber});
      return [where, round].where((s) => s.isNotEmpty).join(' · ');
    case 'online':
      return ref.isEmpty ? t('orderFlow.kind.online') : ref;
    default:
      if (u.orderNumber != null) return '#${u.orderNumber}';
      return ref.isEmpty ? t('orderFlow.kind.counter') : ref;
  }
}

String flowKindLabel(Translator t, String kind) => switch (kind) {
  'round' => t('orderFlow.kind.round'),
  'online' => t('orderFlow.kind.online'),
  _ => t('orderFlow.kind.counter'),
};

String flowStepLabel(
  Translator t, {
  required String step,
  bool onTheWay = false,
}) {
  if (onTheWay) return t('orderFlow.step.on_the_way');
  return switch (step) {
    'ready' => t('orderFlow.step.ready'),
    'handed_over' => t('orderFlow.step.handed_over'),
    'closed_at_till_close' => t('orderFlow.step.closed_at_till_close'),
    'cancelled' => t('orderFlow.step.cancelled'),
    _ => t('orderFlow.step.preparing'),
  };
}

/// The step's words, with "Late" when the unit is.
String flowStepWords(Translator t, FlowUnit u) {
  final step = flowStepLabel(t, step: u.step, onTheWay: u.onTheWay);
  return u.late_ ? '$step · ${t('orderFlow.late')}' : step;
}

/// Late is the warning tone; ready and handed over are green; preparing is
/// the accent.
DashTone flowTone(FlowUnit u) {
  if (u.late_) return DashTone.warning;
  return switch (u.step) {
    'ready' || 'handed_over' => DashTone.success,
    'cancelled' => DashTone.danger,
    'closed_at_till_close' => DashTone.neutral,
    _ => DashTone.accent,
  };
}

/// What happened, for a line of a unit's history.
String flowActionLabel(Translator t, String action) => switch (action) {
  'ready' => t('orderFlow.action.ready'),
  'unready' => t('orderFlow.action.unready'),
  'hand_over' => t('orderFlow.action.hand_over'),
  'close_all' => t('orderFlow.action.close_all'),
  'reopen' => t('orderFlow.action.reopen'),
  'till_close' => t('orderFlow.action.till_close'),
  'cancel' => t('orderFlow.action.cancel'),
  _ => action,
};

String flowSourceLabel(Translator t, String source) => switch (source) {
  'kitchen' => t('orderFlow.source.kitchen'),
  'dashboard' => t('orderFlow.source.dashboard'),
  'system' => t('orderFlow.source.system'),
  _ => t('orderFlow.source.till'),
};

/// Whole minutes between two instants (a wait as the list shows it).
int flowMinutesBetween(DateTime from, DateTime to) {
  final m = to.difference(from).inMinutes;
  return m < 0 ? 0 : m;
}

/// Seconds as "4 min 05 s" (a figure of the speed report); "—" for none.
String flowDuration(Translator t, int? seconds) {
  if (seconds == null) return '—';
  return t(
    'orderFlow.duration',
    args: {'m': seconds ~/ 60, 's': (seconds % 60).toString().padLeft(2, '0')},
  );
}
