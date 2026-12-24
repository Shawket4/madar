// The App versions panel (the web's app-versions.test.tsx): over the branches
// it is the whole shop's, over a branch that branch's; its filters are in the
// address.
import 'package:dashboard_admin/dashboard_admin.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart' show pumpAdmin;
import 'support.dart';

const _shop = '/branches?versions=true';

Finder _in(Finder f) => find.descendant(
  of: find.byKey(const ValueKey('clients-table')),
  matching: f,
);

Map<String, List<String>> _asked(DashHarness h) =>
    h.server.callsTo(DevicesRoutes.clients).last.query;

void main() {
  testWidgets('over the branches: every device of the shop, with its branch', (
    tester,
  ) async {
    final h = await pumpAdmin(tester, _shop);
    expect(_asked(h), {
      'legacy_only': ['false'],
      'days': ['14'],
    });
    expect(clientRows(), findsNWidgets(12));
    expect(_in(find.text('BRANCH')), findsOne);
    expect(_in(find.text('Needs an update')), findsNWidgets(3));
    expect(_in(find.text('Up to date')), findsNWidgets(9));
    expect(_in(find.text('Unknown device')), findsOne);
  });

  testWidgets('over a branch: its own, without the Branch column', (
    tester,
  ) async {
    final h = await pumpAdmin(
      tester,
      '/branches/${SeedIds.zamalek}?versions=true&old=true',
    );
    expect(_asked(h)['branch_id'], [SeedIds.zamalek]);
    expect(_asked(h)['legacy_only'], ['true']);
    expect(_in(find.text('BRANCH')), findsNothing);
    expect(clientRows(), findsOne);
  });

  testWidgets('its filters live in the address; the usual ones are not '
      'written', (tester) async {
    final h = await pumpAdmin(tester, _shop);
    final window = find.byKey(const ValueKey('clients-window'));
    await h.tap(window);
    await h.tap(top('Last 30 days').last);
    expect(h.location.queryParameters['days'], '30');
    expect(_asked(h)['days'], ['30']);
    await h.tap(window);
    await h.tap(top('Last 14 days').last);
    expect(h.location.queryParameters, {'versions': 'true'});
    final old = find.byKey(const ValueKey('clients-legacy-only'));
    await h.tap(old);
    expect(h.location.queryParameters['old'], 'true');
    expect(clientRows(), findsNWidgets(3));
    await h.tap(old);
    expect(h.location.queryParameters, {'versions': 'true'});
  });

  testWidgets('nothing to show says which nothing', (tester) async {
    final b = DevicesBackend();
    b.clients.removeWhere((_) => true);
    final h = await DashHarness.pump(
      tester,
      areas: const [adminArea],
      path: '$_shop&old=true',
      server: b.server,
      db: b.db,
    );
    expect(_in(find.text('Every app is up to date')), findsOne);
    await h.tap(find.byKey(const ValueKey('clients-legacy-only')));
    expect(_in(find.text('No app seen')), findsOne);
  });

  testWidgets('a failed read says so, with Retry', (tester) async {
    final b = DevicesBackend();
    b.server.fail(
      'GET',
      DevicesRoutes.clients,
      MockResponse.error(500, 'Database error: down'),
    );
    final h = await DashHarness.pump(
      tester,
      areas: const [adminArea],
      path: _shop,
      server: b.server,
      db: b.db,
    );
    expect(_in(find.byType(DashErrorState)), findsOne);
    await h.tap(_in(find.text('Retry')));
    expect(clientRows(), findsNWidgets(12));
  });

  testWidgets('who may not edit branches gets no panel, also by its address', (
    tester,
  ) async {
    final h = await pumpAdmin(
      tester,
      '/branches/${SeedIds.zamalek}?versions=true',
      persona: Persona.manager,
    );
    expect(find.byKey(const ValueKey('clients-table')), findsNothing);
    expect(h.server.callsTo(DevicesRoutes.clients), isEmpty);
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    testWidgets('looks right ${size.name} $lang', (tester) async {
      final h = await pumpAdmin(tester, _shop, size: size, locale: lang);
      await h.shot('branches/versions');
    });
  }
}
