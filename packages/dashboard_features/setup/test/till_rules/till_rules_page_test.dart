// Settings › Till rules (`/settings/till-rules`, web
// `till-rules/till-rules-pane.test.tsx`), driven through the real app shell on
// the mock server.
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show Restricted;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/shared/rule_choice.dart';
import 'package:dashboard_setup/src/till_rules/till_rules_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const _org = '/orgs/{id}';
const _branch = '/branches/{id}';

Finder _key(String k) => find.byKey(ValueKey(k));
Finder _in(String section, Finder f) => inside(_key('rules-$section'), f);

typedef _Backend = ({MockServer server, MockDb db});

_Backend _backend({
  Persona persona = Persona.owner,
  Map<String, Object?> zamalek = const {},
}) {
  final m = setupMockServer(persona: persona);
  mockBranchPatch(m.server, m.db);
  m.db['branches'].get(SeedIds.zamalek).addAll(zamalek);
  return m;
}

Future<DashHarness> _pump(WidgetTester tester, _Backend m) => pumpSetup(
  tester,
  path: TillRulesPage.path,
  persona: m.server.persona,
  server: m.server,
  db: m.db,
);

RuleChoice<T> _choice<T extends Object>(WidgetTester tester, String wire) =>
    tester.widget<RuleChoice<T>>(_key('choice-$wire'));

String _name(_Backend m, String id) =>
    m.db['branches'].get(id)['name']! as String;

void main() {
  testWidgets("one Save sends the business's rule and the branch's own, and "
      'nothing else', (tester) async {
    final m = _backend();
    final h = await _pump(tester, m);
    expect(saveButton, findsNothing);
    await h.tap(_in('closing', find.text('Hide')));
    await h.enterText(
      inside(_key('float-${SeedIds.zamalek}'), find.byType(EditableText)),
      '500',
    );
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(m.server.callsTo(_org, method: 'PATCH').single.body, {
      'till_close_report': 'hide',
    });
    final patch = m.server.callsTo(_branch, method: 'PATCH').single;
    expect(patch.path, '/branches/${SeedIds.zamalek}');
    expect(patch.body, {'standard_float': 50000});
    // Read back: nothing left to save, and the answer shows.
    expect(saveButton, findsNothing);
    expect(
      _choice<TillCloseReport>(tester, 'till_close_report').value,
      TillCloseReport.hide,
    );
  });

  testWidgets('an opening float that is no amount is refused, never saved '
      'as no float', (tester) async {
    final m = _backend();
    final h = await _pump(tester, m);
    final float = inside(
      _key('float-${SeedIds.zamalek}'),
      find.byType(EditableText),
    );
    await h.enterText(float, '500 EGP');
    await h.tap(saveButton);
    await h.expectToast(h.t('inputs.unreadable'));
    expect(m.server.callsTo(_branch, method: 'PATCH'), isEmpty);
    await h.enterText(float, '500');
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(m.server.callsTo(_branch, method: 'PATCH').single.body, {
      'standard_float': 50000,
    });
  });

  testWidgets('lists the branch that differs, and taking it off sends null', (
    tester,
  ) async {
    final m = _backend(zamalek: {'serve_pick': 'at_charge'});
    final h = await _pump(tester, m);
    final differ = _key('differ-serve_pick');
    expect(
      inside(differ, find.text(_name(m, SeedIds.zamalek))),
      findsOneWidget,
    );
    expect(inside(differ, find.text(_name(m, SeedIds.maadi))), findsNothing);
    await h.tap(inside(differ, find.byType(DashIconButton)));
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(m.server.callsTo(_branch, method: 'PATCH').single.body, {
      'serve_pick': null,
    });
    expect(m.server.callsTo(_org, method: 'PATCH'), isEmpty);
  });

  testWidgets("a manager who edits branches reads the business's rule and "
      "still sets a branch's own", (tester) async {
    final m = _backend();
    grantOnly(m.server, const ['org.settings.read', 'branches.edit']);
    final h = await _pump(tester, m);
    expect(_choice<ServePick>(tester, 'serve_pick').enabled, isFalse);
    expect(find.text(h.t('tillRules.readOnlyTop')), findsOneWidget);
    final flow = inside(
      _key('flow-${SeedIds.zamalek}'),
      find.byType(DashSwitch),
    );
    expect(tester.widget<DashSwitch>(flow.first).enabled, isTrue);
  });

  testWidgets('whoever edits a branch gets in without reading the business, '
      'and sees its rule from a branch that follows it', (tester) async {
    final m = _backend();
    m.db['orgs'].get(SeedIds.sabahOrg)['serve_pick'] = 'at_handover';
    for (final b in m.db['branches'].rows) {
      b.addAll({
        'serve_pick': null,
        'till_close_report': 'hide',
        'till_close_report_effective': 'hide',
        'order_flow_enabled': true,
      });
    }
    grantOnly(m.server, const ['branches.edit']);
    final h = await _pump(tester, m);
    expect(m.server.callsTo(_org, method: 'GET'), isEmpty);
    final serving = _choice<ServePick>(tester, 'serve_pick');
    expect(serving.value, ServePick.atHandover);
    expect(serving.enabled, isFalse);
    // Every branch has its own closing report, so nothing here knows the
    // business's.
    expect(_choice<TillCloseReport>(tester, 'till_close_report').value, isNull);
    expect(
      _in('closing', find.text(h.t('tillRules.ruleNotShown'))),
      findsOneWidget,
    );
    await h.tap(
      inside(_key('flow-${SeedIds.zamalek}'), find.byType(DashSwitch)).first,
    );
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(m.server.callsTo(_branch, method: 'PATCH').single.body, {
      'order_flow_enabled': false,
    });
    expect(m.server.callsTo(_org, method: 'PATCH'), isEmpty);
  });

  testWidgets('an account with neither right is told so', (tester) async {
    final m = _backend();
    grantOnly(m.server, const ['branches.read']);
    await _pump(tester, m);
    expect(find.byType(Restricted), findsOneWidget);
    expect(find.byType(TillRulesForm), findsNothing);
  });

  testWidgets('At handover says which branches still ask at Charge', (
    tester,
  ) async {
    final m = _backend(zamalek: {'order_flow_enabled': true});
    final h = await _pump(tester, m);
    expect(_key('rules-flow-off'), findsNothing);
    await h.tap(_in('serving', find.text('At handover')));
    final words = tester.widget<Text>(
      inside(_key('rules-flow-off'), find.byType(Text)),
    );
    expect(words.data, contains(_name(m, SeedIds.maadi)));
    expect(words.data, isNot(contains(_name(m, SeedIds.zamalek))));
  });

  testWidgets('names the people whose own setting wins', (tester) async {
    final m = _backend();
    final people = m.db['users'].rows
        .where((u) => u['org_id'] == SeedIds.sabahOrg && u['is_active'] == true)
        .toList();
    people.first['till_close_report'] = 'hide';
    await _pump(tester, m);
    final list = _key('till-close-people');
    expect(
      inside(list, find.text(people.first['name']! as String)),
      findsOneWidget,
    );
    expect(inside(list, find.text(people[1]['name']! as String)), findsNothing);
  });

  testWidgets('hours a bill is old after, left empty or not a number, are '
      'refused, never saved as before', (tester) async {
    final m = _backend();
    final h = await _pump(tester, m);
    final hours = inside(
      _key('old-bills-${SeedIds.zamalek}'),
      find.byType(EditableText),
    );
    for (final typed in ['', '9 hours']) {
      await h.enterText(hours, typed);
      await h.tap(saveButton);
      await h.expectToast(h.t('inputs.unreadable'));
    }
    expect(m.server.callsTo(_branch, method: 'PATCH'), isEmpty);
    await h.enterText(hours, '9');
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(m.server.callsTo(_branch, method: 'PATCH').single.body, {
      'old_bill_hours': 9,
    });
  });

  testWidgets('a refusal names the branch and keeps what is still to save', (
    tester,
  ) async {
    final m = _backend();
    final refusal = MockResponse.error(500, 'Database is resting');
    m.server.fail('PATCH', _branch, refusal);
    final h = await _pump(tester, m);
    await h.tap(_in('closing', find.text('Hide')));
    await h.enterText(
      inside(_key('float-${SeedIds.zamalek}'), find.byType(EditableText)),
      '500',
    );
    await h.tap(saveButton);
    await h.expectToast(
      '${_name(m, SeedIds.zamalek)}: ${h.refusalWords(refusal)}',
    );
    // The business's part went through: only the branch is sent again.
    await h.tap(saveButton);
    expect(m.server.callsTo(_org, method: 'PATCH'), hasLength(1));
    expect(m.server.callsTo(_branch, method: 'PATCH'), hasLength(2));
    await h.flushTimers();
  });

  testWidgets('a failed read says so, with Retry', (tester) async {
    final m = _backend();
    m.server.fail('GET', _org, MockResponse.error(500, 'boom'));
    await _pump(tester, m);
    expect(_key('till-rules-failed'), findsOneWidget);
    expect(find.byType(TillRulesForm), findsNothing);
  });
}
