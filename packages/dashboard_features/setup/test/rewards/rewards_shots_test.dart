// The Rewards pages at a desk in English and on a phone in Arabic: each one
// lays out, and every icon it names is drawn (a name the design system does
// not know draws nothing). With MADAR_SHOTS_DIR set, their pictures.
import 'package:dashboard_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _pages = {
  'overview': '/rewards',
  'members': '/rewards/members',
  'programme': '/rewards/programme',
  'codes': '/rewards/programme?tab=codes',
  'automations': '/rewards/automations',
};

void main() {
  for (final MapEntry(key: name, value: path) in _pages.entries) {
    for (final (size, locale) in [
      (DashSize.desktop, 'en'),
      (DashSize.phone, 'ar'),
    ]) {
      testWidgets('$name, ${size.name} $locale', (tester) async {
        final h = await pumpRewards(
          tester,
          path: path,
          size: size,
          locale: locale,
        );
        final blank = {
          for (final i in tester.widgetList<MadarIcon>(find.byType(MadarIcon)))
            if (i.name != null &&
                !madarIconGlyphs.containsKey(i.name) &&
                !madarIconCatalog.containsKey(i.name))
              i.name,
        };
        expect(blank, isEmpty, reason: 'named, but not drawn');
        await h.shot('rewards/$name');
      });
    }
  }
}
