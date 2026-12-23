// Settings › Bookings in pictures: the form at desktop and phone, English and
// Arabic, and the branch picker. PNGs only with FDASH_SHOTS set.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

void main() {
  for (final size in [DashSize.desktop, DashSize.phone]) {
    for (final lang in ['en', 'ar']) {
      testWidgets('rules, ${size.name} $lang', (tester) async {
        final h = await pumpBookingRules(
          tester,
          query: '?branchId=${SeedIds.heliopolis}',
          size: size,
          locale: lang,
        );
        expect(byKey('bkg-form'), findsOneWidget);
        await h.shot('rules');
      });
    }
  }

  testWidgets('which branch, phone ar', (tester) async {
    final h = await pumpBookingRules(
      tester,
      size: DashSize.phone,
      locale: 'ar',
    );
    expect(byKey('bkg-pick-branch'), findsOneWidget);
    await h.shot('pick-branch');
  });
}
