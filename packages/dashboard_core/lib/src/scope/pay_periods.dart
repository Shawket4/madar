/// This and last pay period, for the top bar's dates (`pay-periods.ts`).
library;

import 'package:dashboard_core/src/api_provider.dart';
import 'package:dashboard_core/src/authz/authz_providers.dart';
import 'package:dashboard_core/src/data/query_cache.dart';
import 'package:dashboard_core/src/format/tz.dart';
import 'package:dashboard_core/src/generated/capabilities.dart';
import 'package:dashboard_core/src/scope/period.dart';
import 'package:dashboard_core/src/scope/scope.dart';
import 'package:dashboard_core/src/session/session.dart';
import 'package:dashboard_kit/dashboard_kit.dart'
    show DashQuickRange, dashQuickRange;
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A pay period in the picker: a range, not a preset of its own (what it
/// chooses is its dates, whatever payroll does next).
class PayPeriodPreset {
  const PayPeriodPreset(this.value, this.labelKey, this.first, this.last);

  /// `this_period` / `last_period`.
  final String value;
  final String labelKey;

  /// Its days, both included.
  final DateTime first;
  final DateTime last;

  /// The day-bounded instants the scope keeps for it.
  PeriodRange rangeIn(String zone) => customDaysRange(zone, first, last);
}

/// The day of the month the business's pay period starts on
/// (`period_start_day`, one of the attendance rules, so reading it takes
/// their right); null when this person or shop has none.
final _periodStartDayProvider = FutureProvider<int?>((ref) async {
  ref.webCache(staleTime: const Duration(seconds: 60));
  final on =
      ref.watch(orgIdProvider) != null &&
      ref.watch(orgModulesProvider.select((m) => m.known && m.has('dawam'))) &&
      ref.watch(
        authzProvider.select(
          (a) => a.canAny(const [Cap.hrRulesView, Cap.hrRulesEdit]),
        ),
      );
  if (!on) return null;
  final s = await ref.watch(apiProvider).staff.getAttendanceSettings();
  return s.periodStartDay;
}, retry: (_, _) => null);

/// The months payroll pays. None until the business's start day is known:
/// guessing the 1st would show another month under this name.
final payPeriodsProvider = Provider.autoDispose<List<PayPeriodPreset>>((ref) {
  final startDay = ref.watch(_periodStartDayProvider).value;
  if (startDay == null) return const [];
  final z = inZone(
    ref.watch(clockProvider)(),
    ref.watch(activeTimezoneProvider),
  );
  PayPeriodPreset period(String value, String labelKey, DashQuickRange kind) {
    final r = dashQuickRange(
      kind,
      today: DateTime(z.year, z.month, z.day),
      periodStartDay: startDay,
    );
    return PayPeriodPreset(value, labelKey, r.from, r.to);
  }

  return [
    period('this_period', 'scope.thisPayPeriod', DashQuickRange.thisPeriod),
    period('last_period', 'scope.lastPayPeriod', DashQuickRange.lastPeriod),
  ];
});
