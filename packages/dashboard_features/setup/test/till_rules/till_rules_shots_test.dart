// Till rules in pictures: desktop and phone, English and Arabic. PNGs only
// with FDASH_SHOTS set.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_setup/src/till_rules/till_rules_page.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

void main() {
  for (final (lang, size) in [
    ('en', DashSize.desktop),
    ('ar', DashSize.desktop),
    ('en', DashSize.phone),
    ('ar', DashSize.phone),
  ]) {
    testWidgets('till rules, ${size.name} $lang', (tester) async {
      final m = setupMockServer();
      m.db['orgs'].get(SeedIds.sabahOrg)['serve_pick'] = 'at_handover';
      m.db['branches'].get(SeedIds.zamalek).addAll({
        'serve_pick': 'at_charge',
        'order_flow_enabled': true,
      });
      final h = await pumpSetup(
        tester,
        path: TillRulesPage.path,
        size: size,
        locale: lang,
        server: m.server,
        db: m.db,
      );
      expect(find.byType(TillRulesForm), findsOneWidget);
      await h.shot('till-rules');
    });
  }
}
