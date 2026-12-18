// Printing (`/settings/printing`), driven through the real app shell on the
// mock server: the business's rule for when kitchen chits print, saved by
// whoever holds org.settings.edit and read-only for a reader. Built like the
// Who's serving pane (`../serve_pick/who_serving_test.dart`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/printing/printing_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../staff_pool/support.dart' show grantOnly;
import '../support.dart';

const _path = '/settings/printing';
const _org = '/orgs/{id}';

const _auto = 'Automatically after the receipt';
const _onTap = 'Only when the Kitchen button is tapped';

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _inPane(Finder f) =>
    find.descendant(of: find.byType(PrintingPage), matching: f);

Finder _text(String s) => _inPane(find.text(s));

DashRadioGroup<String> _choice(WidgetTester tester) =>
    tester.widget<DashRadioGroup<String>>(_key('prt-choice'));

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
  testWidgets('the rule, chosen between two, with the help and the levels '
      'note; an org that sends none reads as automatic', (tester) async {
    final m = setupMockServer();
    // The seeded org carries no rule: an older server.
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['kitchen_chit_print'], isNull);
    final h = await _pump(tester, backend: m);
    expect(_text('Printing'), findsWidgets);
    expect(_text('Kitchen chits'), findsOneWidget);
    expect(_text(h.t('printing.kitchenChitsHelp')), findsOneWidget);
    expect(_text(_auto), findsOneWidget);
    expect(_text(_onTap), findsOneWidget);
    expect(_text(h.t('printing.levelsNote')), findsOneWidget);
    expect(_choice(tester).value, kitchenChitAuto);
    expect(_choice(tester).enabled, isTrue);
    expect(_key('prt-ro'), findsNothing);
  });

  testWidgets('the saved rule is what shows', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['kitchen_chit_print'] = 'on_tap';
    await _pump(tester, backend: m);
    expect(_choice(tester).value, kitchenChitOnTap);
  });

  testWidgets('Save stays off until the rule changes; it sends '
      'kitchen_chit_print alone, says so, and reads the org again', (
    tester,
  ) async {
    final m = setupMockServer();
    final h = await _pump(tester, backend: m);
    expect(tester.widget<DashButton>(_key('prt-save')).onPressed, isNull);
    final orgReads = m.server.callsTo(_org, method: 'GET').length;
    await h.tap(_text(_onTap));
    expect(_choice(tester).value, kitchenChitOnTap);
    await h.tap(_key('prt-save'));
    await h.expectToast(h.t('printing.saved'));
    final patches = m.server.callsTo(_org, method: 'PATCH');
    expect(patches, hasLength(1));
    expect(patches.single.path, '/orgs/${SeedIds.sabahOrg}');
    expect(patches.single.body, {'kitchen_chit_print': 'on_tap'});
    expect(
      m.db['orgs'].get(SeedIds.sabahOrg)['kitchen_chit_print'],
      'on_tap',
    );
    expect(m.server.callsTo(_org, method: 'GET').length, greaterThan(orgReads));
    expect(_choice(tester).value, kitchenChitOnTap);
    expect(tester.widget<DashButton>(_key('prt-save')).onPressed, isNull);
  });

  testWidgets("a refused save says the server's words and keeps the choice", (
    tester,
  ) async {
    final m = setupMockServer();
    final refusal = MockResponse.error(500, 'Database is resting');
    m.server.fail('PATCH', _org, refusal);
    final h = await _pump(tester, backend: m);
    await h.tap(_text(_onTap));
    await h.tap(_key('prt-save'));
    await h.expectToast(h.refusalWords(refusal));
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['kitchen_chit_print'], isNull);
    expect(_choice(tester).value, kitchenChitOnTap);
    expect(tester.widget<DashButton>(_key('prt-save')).onPressed, isNotNull);
  });

  testWidgets('a reader (org.settings.read alone): the note, the choices '
      'disabled, no Save', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['kitchen_chit_print'] = 'on_tap';
    grantOnly(m.server, const ['org.settings.read', 'branches.read']);
    final h = await _pump(tester, backend: m);
    expect(_text(h.t('printing.readOnly')), findsOneWidget);
    expect(_choice(tester).enabled, isFalse);
    expect(_choice(tester).value, kitchenChitOnTap);
    expect(_key('prt-save'), findsNothing);
  });

  testWidgets('without org.settings.read: the lock, the org never asked', (
    tester,
  ) async {
    final h = await _pump(tester, persona: Persona.manager);
    expect(_key('prt-restricted'), findsOneWidget);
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
    expect(_key('prt-card'), findsNothing);
    m.server.clearFailures();
    await h.tap(_inPane(find.text('Retry')));
    expect(_key('prt-card'), findsOneWidget);
  });

  testWidgets('in Arabic', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['kitchen_chit_print'] = 'on_tap';
    await _pump(tester, backend: m, locale: 'ar');
    for (final s in [
      'تذاكر المطبخ',
      'تلقائيًا بعد الإيصال',
      'فقط عند الضغط على زر المطبخ',
    ]) {
      expect(_text(s), findsOneWidget, reason: s);
    }
    expect(_choice(tester).value, kitchenChitOnTap);
  });
}
