// The Who's serving screenshot matrix: the pane with a branch of its own
// rule listed, at every size in {en light, ar dark}, and the read-only state
// at desktop-en-light and phone-ar-light. Writes PNGs only with FDASH_SHOTS
// set; every case also asserts what it shows, so it is a test either way.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_setup/src/serve_pick/who_serving_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../staff_pool/support.dart' show grantOnly;
import '../support.dart';

Finder _key(String k) => find.byKey(ValueKey(k));

({MockServer server, MockDb db}) _backend() {
  final m = setupMockServer();
  m.db['orgs'].get(SeedIds.sabahOrg)['serve_pick'] = 'at_handover';
  m.db['branches'].get(SeedIds.zamalek)['serve_pick'] = 'at_charge';
  return m;
}

void main() {
  for (final size in DashSize.values) {
    for (final (lang, dark) in [('en', false), ('ar', true)]) {
      testWidgets('default, ${size.name} $lang', (tester) async {
        final m = _backend();
        final h = await pumpSetup(
          tester,
          path: WhoServingPage.path,
          size: size,
          locale: lang,
          dark: dark,
          server: m.server,
          db: m.db,
        );
        expect(_key('wsv-choice'), findsOneWidget);
        expect(_key('wsv-override-${SeedIds.zamalek}'), findsOneWidget);
        await h.shot('who-serving/default');
      });
    }
  }

  for (final (lang, size) in [
    ('en', DashSize.desktop),
    ('ar', DashSize.phone),
  ]) {
    testWidgets('read-only, ${size.name} $lang', (tester) async {
      final m = _backend();
      grantOnly(m.server, const ['org.settings.read', 'branches.read']);
      final h = await pumpSetup(
        tester,
        path: WhoServingPage.path,
        size: size,
        locale: lang,
        server: m.server,
        db: m.db,
      );
      expect(_key('wsv-ro'), findsOneWidget);
      expect(_key('wsv-save'), findsNothing);
      await h.shot('who-serving/read-only');
    });
  }
}
