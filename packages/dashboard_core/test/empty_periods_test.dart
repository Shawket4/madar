import 'package:dashboard_api/dashboard_api.dart' show TimeseriesPoint;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

TimeseriesPoint _sold(String day) => TimeseriesPoint.fromJson({
  'period': '${day}T00:00:00',
  'orders': 1,
  'revenue': 5000,
  'revenue_by_method': const <String, Object?>{},
  'addons': 0,
  'discount': 0,
  'line_items': 1,
  'tax': 0,
  'voided': 0,
});

void main() {
  const f = DashFormat();
  List<(String, int)> filled(
    List<TimeseriesPoint> points,
    String to,
    String granularity,
  ) => [
    for (final p in withEmptyPeriods(
      f,
      points,
      from: '2026-09-28T21:00:00Z',
      to: '${to}T20:59:59Z',
      now: DateTime.utc(2026, 10, 2, 9),
      granularity: granularity,
    ))
      (p.period.substring(0, 10), p.revenue),
  ];

  test('a closed day stands at zero, and days still to come do not', () {
    final points = [_sold('2026-09-29'), _sold('2026-10-01')];
    const upToToday = [
      ('2026-09-29', 5000),
      ('2026-09-30', 0),
      ('2026-10-01', 5000),
      ('2026-10-02', 0),
    ];
    expect(filled(points, '2026-10-31', 'daily'), upToToday);
    expect(filled(points, '2026-10-01', 'daily'), upToToday.sublist(0, 3));
  });

  test('months start on the 1st; hours and an empty period stay as sent', () {
    expect(filled([_sold('2026-10-01')], '2026-10-31', 'monthly'), [
      ('2026-09-01', 0),
      ('2026-10-01', 5000),
    ]);
    expect(filled([_sold('2026-10-01')], '2026-10-31', 'hourly'), [
      ('2026-10-01', 5000),
    ]);
    expect(filled([], '2026-10-31', 'daily'), isEmpty);
  });
}
