// Who's serving (`/settings/who-serving`, web
// `features/serve-pick/who-serving-pane.test.tsx`), driven through the real
// app shell on the mock server: the business's rule, saved by whoever holds
// org.settings.edit and read-only for a reader; the branches with a rule of
// their own listed under it, with the way to Branches.
import 'package:dashboard_api/dashboard_api.dart' show ServePick;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/serve_pick/who_serving_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../staff_pool/support.dart' show grantOnly;
import '../support.dart';

const _path = '/settings/who-serving';
const _org = '/orgs/{id}';

const _offHint = 'Each sale is credited to whoever is signed in on the till.';
const _chargeHint = "The till asks who's serving before it takes the payment.";
const _handoverHint =
    'The till takes the payment first and asks who served each order when it '
    'is handed over. Online orders are still asked at Charge, and branches '
    'with the order flow off ask at Charge.';

Finder _key(String k) => find.byKey(ValueKey(k));

Finder _inPane(Finder f) =>
    find.descendant(of: find.byType(WhoServingPage), matching: f);

Finder _text(String s) => _inPane(find.text(s));

DashRadioGroup<ServePick> _choice(WidgetTester tester) =>
    tester.widget<DashRadioGroup<ServePick>>(_key('wsv-choice'));

/// The business's rule on the seeded Sabah row.
void _orgRule(MockDb db, String v) =>
    db['orgs'].get(SeedIds.sabahOrg)['serve_pick'] = v;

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
  testWidgets("the business's rule, chosen among three, each with its line", (
    tester,
  ) async {
    final m = setupMockServer();
    _orgRule(m.db, 'at_charge');
    await _pump(tester, backend: m);
    expect(_text("Who's serving"), findsWidgets);
    expect(_text('When the till asks'), findsOneWidget);
    expect(_choice(tester).value, ServePick.atCharge);
    expect(_choice(tester).enabled, isTrue);
    for (final s in [
      'Off',
      _offHint,
      'At Charge',
      _chargeHint,
      'At handover',
      _handoverHint,
    ]) {
      expect(_text(s), findsOneWidget, reason: s);
    }
    expect(_key('wsv-ro'), findsNothing);
  });

  testWidgets('Save stays off until the rule changes; it sends serve_pick '
      'alone, says so, and reads the org and the branches again', (
    tester,
  ) async {
    final m = setupMockServer();
    final h = await _pump(tester, backend: m);
    expect(_choice(tester).value, ServePick.off);
    expect(tester.widget<DashButton>(_key('wsv-save')).onPressed, isNull);
    final orgReads = m.server.callsTo(_org, method: 'GET').length;
    final branchReads = m.server.callsTo('/branches', method: 'GET').length;
    await h.tap(_text('At handover'));
    expect(_choice(tester).value, ServePick.atHandover);
    await h.tap(_key('wsv-save'));
    await h.expectToast("Who's serving saved");
    final patches = m.server.callsTo(_org, method: 'PATCH');
    expect(patches, hasLength(1));
    expect(patches.single.path, '/orgs/${SeedIds.sabahOrg}');
    expect(patches.single.body, {'serve_pick': 'at_handover'});
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['serve_pick'], 'at_handover');
    expect(m.server.callsTo(_org, method: 'GET').length, greaterThan(orgReads));
    expect(
      m.server.callsTo('/branches', method: 'GET').length,
      greaterThan(branchReads),
    );
    expect(_choice(tester).value, ServePick.atHandover);
    expect(tester.widget<DashButton>(_key('wsv-save')).onPressed, isNull);
  });

  testWidgets("a refused save says the server's words and keeps the choice", (
    tester,
  ) async {
    final m = setupMockServer();
    final refusal = MockResponse.error(500, 'Database is resting');
    m.server.fail('PATCH', _org, refusal);
    final h = await _pump(tester, backend: m);
    await h.tap(_text('At Charge'));
    await h.tap(_key('wsv-save'));
    await h.expectToast(h.refusalWords(refusal));
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['serve_pick'], 'off');
    expect(_choice(tester).value, ServePick.atCharge);
    expect(tester.widget<DashButton>(_key('wsv-save')).onPressed, isNotNull);
  });

  testWidgets('a reader (org.settings.read alone): the note, the choices '
      'disabled, no Save', (tester) async {
    final m = setupMockServer();
    _orgRule(m.db, 'at_charge');
    grantOnly(m.server, const ['org.settings.read', 'branches.read']);
    final h = await _pump(tester, backend: m);
    expect(_text(h.t('servePick.readOnly')), findsOneWidget);
    expect(
      _text(
        'You can see this setting, but only an owner or admin can change '
        'it.',
      ),
      findsOneWidget,
    );
    expect(_choice(tester).enabled, isFalse);
    expect(_choice(tester).value, ServePick.atCharge);
    expect(_key('wsv-save'), findsNothing);
  });

  testWidgets('without org.settings.read: the lock and its words, the org '
      'never asked', (tester) async {
    final h = await _pump(tester, persona: Persona.manager);
    expect(_key('wsv-restricted'), findsOneWidget);
    expect(_text('Not available on this account'), findsOneWidget);
    expect(
      _text(
        "Your account can't see this setting. The owner can give you "
        'access.',
      ),
      findsOneWidget,
    );
    expect(h.server.callsTo(_org, method: 'GET'), isEmpty);
  });

  testWidgets('the branches with their own rule are listed by name with it, '
      'and the way to Branches; with none, nothing is', (tester) async {
    final m = setupMockServer();
    m.db['branches'].get(SeedIds.maadi)['serve_pick'] = 'at_handover';
    m.db['branches'].get(SeedIds.zamalek)['serve_pick'] = 'off';
    final h = await _pump(tester, backend: m);
    expect(_text('Branches with their own rule'), findsOneWidget);
    for (final (id, name, rule) in [
      (SeedIds.maadi, 'Maadi', 'At handover'),
      (SeedIds.zamalek, 'Zamalek', 'Off'),
    ]) {
      final row = _key('wsv-override-$id');
      expect(
        find.descendant(of: row, matching: find.text(name)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.text(rule)),
        findsOneWidget,
      );
    }
    expect(_key('wsv-override-${SeedIds.heliopolis}'), findsNothing);
    expect(
      tester.getTopLeft(_key('wsv-override-${SeedIds.maadi}')).dy,
      lessThan(tester.getTopLeft(_key('wsv-override-${SeedIds.zamalek}')).dy),
    );
    await h.tap(_text("Change a branch's own rule in Branches."));
    expect(h.location.path, '/branches');
  });

  testWidgets('no branch with its own rule: no list', (tester) async {
    await _pump(tester);
    expect(_key('wsv-overrides'), findsNothing);
    expect(_text('Branches with their own rule'), findsNothing);
  });

  testWidgets('Charge channel prices online: off by default; a flip sends '
      'charge_channel_prices alone and says so', (tester) async {
    final m = setupMockServer();
    final h = await _pump(tester, backend: m);
    DashSwitch sw() => tester.widget<DashSwitch>(
      find.descendant(
        of: _key('ccp-switch'),
        matching: find.byType(DashSwitch),
      ),
    );
    expect(_text('Charge channel prices online'), findsOneWidget);
    expect(sw().value, isFalse);
    await h.tap(
      find.descendant(
        of: _key('ccp-switch'),
        matching: find.byType(DashSwitch),
      ),
    );
    await h.expectToast('Saved');
    final patches = m.server.callsTo(_org, method: 'PATCH');
    expect(patches, hasLength(1));
    expect(patches.single.body, {'charge_channel_prices': true});
    expect(m.db['orgs'].get(SeedIds.sabahOrg)['charge_channel_prices'], isTrue);
    expect(sw().value, isTrue);
  });

  testWidgets('Charge channel prices online: a reader sees it disabled and '
      'sends nothing', (tester) async {
    final m = setupMockServer();
    m.db['orgs'].get(SeedIds.sabahOrg)['charge_channel_prices'] = true;
    grantOnly(m.server, const ['org.settings.read', 'branches.read']);
    await _pump(tester, backend: m);
    final sw = tester.widget<DashSwitch>(
      find.descendant(
        of: _key('ccp-switch'),
        matching: find.byType(DashSwitch),
      ),
    );
    expect(sw.value, isTrue);
    expect(sw.enabled, isFalse);
    expect(m.server.callsTo(_org, method: 'PATCH'), isEmpty);
  });

  testWidgets('Charge channel prices online: its Arabic label', (tester) async {
    await _pump(tester, locale: 'ar');
    expect(find.text('تحصيل أسعار القنوات أونلاين'), findsOneWidget);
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
    expect(_key('wsv-card'), findsNothing);
    m.server.clearFailures();
    await h.tap(_inPane(find.text('Retry')));
    expect(_key('wsv-card'), findsOneWidget);
  });

  testWidgets("in Arabic, with the till's words", (tester) async {
    final m = setupMockServer();
    _orgRule(m.db, 'at_charge');
    await _pump(tester, backend: m, locale: 'ar');
    expect(_text('متى يسأل الكاشير'), findsOneWidget);
    for (final s in ['متوقف', 'عند التحصيل', 'عند التسليم']) {
      expect(_text(s), findsOneWidget, reason: s);
    }
    expect(_choice(tester).value, ServePick.atCharge);
  });
}
