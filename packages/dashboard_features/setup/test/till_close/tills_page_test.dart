// Tills (`/settings/tills`, Release D S13): what a till shows after closing,
// driven through the real app shell on the mock server. The business's
// choice is saved by whoever holds org.settings.edit and read-only for a
// reader; under it a summary lists the business, each branch (own or
// following) and the people with their own setting. Built like Printing
// (`../printing/printing_test.dart`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/till_close/tills_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../staff_pool/support.dart' show grantOnly;
import '../support.dart';

const _path = '/settings/tills';
const _org = '/orgs/{id}';

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _inPane(Finder f) =>
    find.descendant(of: find.byType(TillsPage), matching: f);

Finder _text(String s) => _inPane(find.text(s));

DashRadioGroup<String> _choice(WidgetTester tester) =>
    tester.widget<DashRadioGroup<String>>(_key('tills-choice'));

Future<DashHarness> _pump(
  WidgetTester tester, {
  ({MockServer server, MockDb db})? backend,
  Persona persona = Persona.owner,
  String locale = 'en',
}) {
  final b = backend ?? setupMockServer(persona: persona);
  return pumpSetup(
    tester,
    path: _path,
    persona: persona,
    locale: locale,
    server: b.server,
    db: b.db,
  );
}

void main() {
  testWidgets('shows the business rule (show when the org sends none), the '
      'note, and the summary', (tester) async {
    final m = setupMockServer();
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['till_close_report'], isNull);
    final h = await _pump(tester, backend: m);
    expect(_text('Tills'), findsWidgets);
    expect(_text(h.t('tillClose.paneDesc')), findsOneWidget);
    expect(_text(h.t('tillClose.show')), findsOneWidget);
    expect(_text(h.t('tillClose.hide')), findsOneWidget);
    expect(_text(h.t('tillClose.versionNote')), findsOneWidget);
    expect(_choice(tester).value, tillCloseShow);
    expect(_choice(tester).enabled, isTrue);
    expect(_key('tills-ro'), findsNothing);
    expect(_key('tills-row-business'), findsOneWidget);
    expect(_text(h.t('tillClose.businessRow')), findsOneWidget);
  });

  testWidgets('the saved rule is what shows', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['till_close_report'] = 'hide';
    await _pump(tester, backend: m);
    expect(_choice(tester).value, tillCloseHide);
  });

  testWidgets('Save stays off until the rule changes; Hide sends '
      'till_close_report alone, says so, and reads the org again', (
    tester,
  ) async {
    final m = setupMockServer();
    final h = await _pump(tester, backend: m);
    expect(tester.widget<DashButton>(_key('tills-save')).onPressed, isNull);
    final orgReads = m.server.callsTo(_org, method: 'GET').length;
    await h.tap(_text(h.t('tillClose.hide')));
    expect(_choice(tester).value, tillCloseHide);
    await h.tap(_key('tills-save'));
    await h.expectToast(h.t('tillClose.saved'));
    final patches = m.server.callsTo(_org, method: 'PATCH');
    expect(patches, hasLength(1));
    expect(patches.single.path, '/orgs/${SeedIds.sabahOrg}');
    expect(patches.single.body, {'till_close_report': 'hide'});
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['till_close_report'], 'hide');
    expect(m.server.callsTo(_org, method: 'GET').length, greaterThan(orgReads));
    expect(_choice(tester).value, tillCloseHide);
    expect(tester.widget<DashButton>(_key('tills-save')).onPressed, isNull);
  });

  testWidgets("a refused save says the server's words and keeps the choice", (
    tester,
  ) async {
    final m = setupMockServer();
    final refusal = MockResponse.error(500, 'Database is resting');
    m.server.fail('PATCH', _org, refusal);
    final h = await _pump(tester, backend: m);
    await h.tap(_text(h.t('tillClose.hide')));
    await h.tap(_key('tills-save'));
    await h.expectToast(h.refusalWords(refusal));
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['till_close_report'], isNull);
    expect(_choice(tester).value, tillCloseHide);
    expect(tester.widget<DashButton>(_key('tills-save')).onPressed, isNotNull);
  });

  testWidgets('the summary: a branch with its own rule, one that follows the '
      'business, and the people with their own setting', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['till_close_report'] = 'hide';
    m.db['branches'].get(SeedIds.zamalek)['till_close_report'] = 'show';
    final user = m.db['users'].rows.firstWhere(
      (u) => u['org_id'] == SeedIds.sabahOrg && u['deleted_at'] == null,
    );
    user['till_close_report'] = 'show';
    final h = await _pump(tester, backend: m);
    final own = m.db['branches'].get(SeedIds.zamalek)['name']! as String;
    expect(_key('tills-row-branch-${SeedIds.zamalek}'), findsOneWidget);
    expect(_text(own), findsOneWidget);
    // Zamalek's own Show wins over the business's Hide.
    expect(
      find.descendant(
        of: _key('tills-row-branch-${SeedIds.zamalek}'),
        matching: find.text(h.t('tillClose.outcomeShow')),
      ),
      findsOneWidget,
    );
    // Heliopolis follows the business: hide.
    expect(
      find.descendant(
        of: _key('tills-row-branch-${SeedIds.heliopolis}'),
        matching: find.text(
          h.t(
            'tillClose.followBusiness',
            args: {'rule': h.t('tillClose.ruleHide')},
          ),
        ),
      ),
      findsOneWidget,
    );
    expect(_text(h.t('tillClose.tellers')), findsOneWidget);
    expect(_key('tills-row-user-${user['name']}'), findsOneWidget);
    expect(_key('tills-no-tellers'), findsNothing);
  });

  testWidgets('no one with their own setting: the empty line', (tester) async {
    final h = await _pump(tester);
    expect(_key('tills-no-tellers'), findsOneWidget);
    expect(_text(h.t('tillClose.noTellers')), findsOneWidget);
  });

  testWidgets('a reader (org.settings.read alone): the note, the choice '
      'disabled, no Save', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['till_close_report'] = 'hide';
    grantOnly(m.server, const ['org.settings.read', 'branches.read']);
    final h = await _pump(tester, backend: m);
    expect(_text(h.t('tillClose.readOnly')), findsOneWidget);
    expect(_choice(tester).enabled, isFalse);
    expect(_choice(tester).value, tillCloseHide);
    expect(_key('tills-save'), findsNothing);
  });

  testWidgets('without org.settings.read: the lock, the org never asked', (
    tester,
  ) async {
    final h = await _pump(tester, persona: Persona.manager);
    expect(_key('tills-restricted'), findsOneWidget);
    expect(_text('Not available on this account'), findsOneWidget);
    expect(h.server.callsTo(_org, method: 'GET'), isEmpty);
  });

  testWidgets('a failed read: its words, and Retry asks again', (tester) async {
    final m = setupMockServer();
    m.server.fail(
      'GET',
      _org,
      MockResponse.error(500, 'Database is resting'),
      times: null,
    );
    final h = await _pump(tester, backend: m);
    expect(_text("Couldn't load this setting"), findsOneWidget);
    expect(_key('tills-card'), findsNothing);
    m.server.clearFailures();
    await h.tap(_inPane(find.text('Retry')));
    expect(_key('tills-card'), findsOneWidget);
  });

  testWidgets('in Arabic', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['till_close_report'] = 'hide';
    await _pump(tester, backend: m, locale: 'ar');
    for (final s in ['الورديات', 'عرض', 'إخفاء']) {
      expect(_text(s), findsWidgets, reason: s);
    }
    expect(_choice(tester).value, tillCloseHide);
  });
}
