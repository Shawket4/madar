// The Tap to identify card's screenshot matrix: its default state (taps on,
// two stands) at every size in {en light, ar dark}, and its other states
// (off, All branches, loading, failed, the two confirms, the code) at
// desktop-en-light and phone-ar-light. Writes PNGs only with FDASH_SHOTS set.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_setup/src/mock/loyalty_tap_mock.dart';
import 'package:dashboard_setup/src/mock/payment_methods_mock.dart' show PmSeed;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const _card = ValueKey('loyalty-tap');

final String _zamalek = SeedIds.zamalek;

/// Zamalek with taps on: the counter rings every till, the terrace one.
({MockServer server, MockDb db}) _on() {
  final m = loyaltyServer();
  seedTaps(m.db, _zamalek, enabled: true, stands: const ['Counter', 'Terrace']);
  tapStandRows(m.db, _zamalek).last['device_id'] = PmSeed.deviceId(
    'zamalek',
    'T2',
  );
  return m;
}

Future<DashHarness> _pump(
  WidgetTester tester, {
  required DashSize size,
  required String lang,
  bool dark = false,
  ({MockServer server, MockDb db})? backend,
  bool allBranches = false,
}) => pumpLoyalty(
  tester,
  query: allBranches ? '' : atBranch(_zamalek),
  size: size,
  locale: lang,
  dark: dark,
  backend: backend,
);

/// Brings the card to the top of the screen, then shoots.
Future<void> _shoot(DashHarness h, String name) async {
  await Scrollable.ensureVisible(
    h.tester.element(find.byKey(_card)),
    alignment: 0.05,
  );
  await h.settle(rounds: 2);
  await h.shot('loyalty/tap-$name');
}

String _firstStand(MockDb db) =>
    tapStandRows(db, _zamalek).first['id']! as String;

void main() {
  for (final size in DashSize.values) {
    for (final (lang, dark) in [('en', false), ('ar', true)]) {
      testWidgets('on with two stands, ${size.name} $lang', (tester) async {
        final h = await _pump(
          tester,
          size: size,
          lang: lang,
          dark: dark,
          backend: _on(),
        );
        expect(find.byKey(_card), findsOneWidget);
        await _shoot(h, 'on');
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    final tag = '${size.name} $lang';

    testWidgets('off, $tag', (tester) async {
      final h = await _pump(tester, size: size, lang: lang);
      await _shoot(h, 'off');
    });

    testWidgets('All branches, $tag', (tester) async {
      final h = await _pump(tester, size: size, lang: lang, allBranches: true);
      await _shoot(h, 'pick-branch');
    });

    testWidgets('loading, $tag', (tester) async {
      final m = loyaltyServer();
      final gate = m.server.hold('GET', TapRoutes.settings);
      final h = await _pump(tester, size: size, lang: lang, backend: m);
      await _shoot(h, 'loading');
      gate.release();
      await h.settle();
    });

    testWidgets('failed, $tag', (tester) async {
      final m = loyaltyServer();
      m.server.fail(
        'GET',
        TapRoutes.settings,
        MockResponse.error(500, 'Database error: timeout'),
      );
      final h = await _pump(tester, size: size, lang: lang, backend: m);
      await _shoot(h, 'failed');
    });

    testWidgets('a retired till and a bad name, $tag', (tester) async {
      final m = _on();
      final h = await _pump(tester, size: size, lang: lang, backend: m);
      final id = _firstStand(m.db);
      await h.enterText(find.byKey(ValueKey('loyalty-tap-name-$id')), '  ');
      await h.tap(find.byKey(ValueKey('loyalty-tap-save-$id')));
      await _shoot(h, 'name-required');
    });

    testWidgets('New address confirm, $tag', (tester) async {
      final m = _on();
      final h = await _pump(tester, size: size, lang: lang, backend: m);
      await h.tap(
        find.byKey(ValueKey('loyalty-tap-renew-${_firstStand(m.db)}')),
      );
      await h.shot('loyalty/tap-renew-confirm');
      await h.tap(find.text(h.t('common.cancel')).last);
    });

    testWidgets('Remove confirm, $tag', (tester) async {
      final m = _on();
      final h = await _pump(tester, size: size, lang: lang, backend: m);
      await h.tap(
        find.byKey(ValueKey('loyalty-tap-remove-${_firstStand(m.db)}')),
      );
      await h.shot('loyalty/tap-remove-confirm');
      await h.tap(find.text(h.t('common.cancel')).last);
    });

    testWidgets('the printable code, $tag', (tester) async {
      final m = _on();
      final h = await _pump(tester, size: size, lang: lang, backend: m);
      await h.tap(
        find.byKey(ValueKey('loyalty-tap-code-${_firstStand(m.db)}')),
      );
      await h.shot('loyalty/tap-code');
    });
  }
}
