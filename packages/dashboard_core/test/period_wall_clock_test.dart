// FDASH-W2-10: the sales timeseries' periods are the server's naive wall
// clock in the branch's zone (`to_char(... AT TIME ZONE ...)`, no offset).
// Read as `new Date()` reads them, they were the DEVICE's local time: on a
// laptop ahead of the branch (Riyadh, Dubai) every daily label of Reports >
// Financial > Revenue was a day early and December read "Nov 2026". A
// period with no offset is now shown as it is, whatever the zones.
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const grains = ['hourly', 'daily', 'monthly', 'peak_hours', 'peak_days'];
  // Zones far apart: whatever this machine's zone, reading the wall clock in
  // it lands on another day in at least one of them.
  const zones = [
    'Africa/Cairo',
    'Asia/Riyadh',
    'Pacific/Pago_Pago',
    'Pacific/Kiritimati',
  ];

  test('a period with no offset reads as its own wall clock', () {
    for (final zone in zones) {
      final f = DashFormat(lang: 'en', timezone: zone);
      expect(f.fmtPeriodNamed('2026-12-01T00:00:00', 'daily'), '1 Dec');
      expect(f.fmtPeriodNamed('2026-12-01T00:00:00', 'monthly'), 'Dec 2026');
      for (final g in grains) {
        for (final p in [
          '2026-12-01T00:00:00',
          '2026-12-31T23:00:00',
          '2026-03-08T13:30:00',
        ]) {
          expect(
            f.fmtPeriodNamed(p, g),
            f.copyWith(timezone: 'UTC').fmtPeriodNamed('${p}Z', g),
            reason: '$zone $g $p',
          );
        }
      }
    }
  });

  test('an instant with an offset is still read in the zone', () {
    final cairo = DashFormat(lang: 'en', timezone: 'Africa/Cairo');
    expect(cairo.fmtPeriodNamed('2026-11-30T22:00:00Z', 'daily'), '1 Dec');
    expect(cairo.fmtPeriodNamed('2026-11-30T21:00:00Z', 'daily'), '30 Nov');
  });
}
