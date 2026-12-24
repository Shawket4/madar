/// The sales over time with its closed days back in.
library;

import 'package:dashboard_api/dashboard_api.dart' show TimeseriesPoint;
import 'package:dashboard_core/src/format/format.dart';

/// The server answers only periods that had an order; the others are put back
/// at zero, so a closed day is a gap on the axis. [from] and [to] are the
/// scope's instants, read in the active zone; days after [now] are left out.
List<TimeseriesPoint> withEmptyPeriods(
  DashFormat f,
  List<TimeseriesPoint> points, {
  required String from,
  required String to,
  required DateTime now,
  required String granularity,
}) {
  final monthly = granularity == 'monthly';
  if (points.isEmpty || from.isEmpty) return points;
  if (!monthly && granularity != 'daily') return points;
  DateTime dayOf(String iso) {
    final p = f.cairoParts(iso);
    return DateTime.utc(p.y, p.m + 1, p.d);
  }

  final start = dayOf(from);
  final today = dayOf(now.toUtc().toIso8601String());
  final last = dayOf(to);
  final end = last.isBefore(today) ? last : today;
  String day(DateTime d) => d.toIso8601String().substring(0, 10);
  final byDay = {for (final p in points) p.period.substring(0, 10): p};
  for (
    var d = monthly ? DateTime.utc(start.year, start.month) : start;
    !d.isAfter(end);
    d = monthly
        ? DateTime.utc(d.year, d.month + 1)
        : DateTime.utc(d.year, d.month, d.day + 1)
  ) {
    byDay[day(d)] ??= TimeseriesPoint(
      period: '${day(d)}T00:00:00',
      addons: 0,
      discount: 0,
      lineItems: 0,
      orders: 0,
      revenue: 0,
      revenueByMethod: const <String, Object?>{},
      tax: 0,
      voided: 0,
    );
  }
  return [for (final k in byDay.keys.toList()..sort()) byDay[k]!];
}
