// Settings › Plan (`/settings/plan`, web `features/settings/plan-pane.tsx`): a
// Free shop's limits, and which till each branch sells on.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/plan/plan_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

const _plan = '/orgs/{id}/plan';
const _active = '/orgs/{id}/plan/active-till';

Finder _key(String k) => find.byKey(ValueKey(k));

Map<String, Object?> _till(String id, {required bool active}) => {
  'device_id': id,
  'code': id.toUpperCase(),
  'label': id == 't1' ? 'Counter' : null,
  'active': active,
  'last_sale_at': active ? '2026-10-10T09:00:00Z' : null,
  'last_seen_at': '2026-10-10T09:30:00Z',
};

Map<String, Object?> _state({String plan = 'free'}) => {
  'org_id': SeedIds.sabahOrg,
  'plan': plan,
  'signup_source': 'self',
  'branch_limit': 1,
  'live_branches': 2,
  'over_branch_limit': plan == 'free',
  'inactive_tills': 1,
  'entitlements': <String, Object?>{},
  'addons': <String>[],
  'branches': [
    {
      'branch_id': SeedIds.zamalek,
      'name': 'Zamalek',
      'tills': [_till('t1', active: true), _till('t2', active: false)],
    },
  ],
};

Future<DashHarness> _pump(
  WidgetTester tester, {
  String plan = 'free',
  Persona persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  void Function(MockServer server)? edit,
}) {
  final m = setupMockServer(persona: persona);
  edit?.call(m.server);
  m.server
    ..on('GET', _plan, (_) => MockResponse.ok(_state(plan: plan)))
    ..on('PUT', _active, (_) => MockResponse.ok(_state(plan: plan)));
  return pumpSetup(
    tester,
    path: PlanPage.path,
    persona: persona,
    size: size,
    locale: locale,
    server: m.server,
    db: m.db,
  );
}

void main() {
  testWidgets('the limits, and each branch with its tills', (tester) async {
    final h = await _pump(tester);
    expect(_key('plan-free'), findsOneWidget);
    expect(_key('plan-over-branches'), findsOneWidget);
    expect(find.text('Counter'), findsOneWidget);
    expect(find.text('T2'), findsOneWidget);
    // Only the till that is off can be switched to.
    expect(find.text(h.t('plan.pane.switch')), findsOneWidget);
    await h.shot('plan');
  });

  testWidgets('switching asks first, says which till stops, and sends the '
      'branch and the till', (tester) async {
    final h = await _pump(tester);
    await h.tap(find.text(h.t('plan.pane.switch')));
    expect(
      find.text(h.t('plan.pane.switchBody', args: {'others': 'Counter'})),
      findsOneWidget,
    );
    await h.tap(
      inside(
        find.byType(DashConfirmDialog),
        find.text(h.t('plan.pane.switch')),
      ),
    );
    await h.expectToast(h.t('plan.pane.switched'));
    expect(h.server.callsTo(_active, method: 'PUT').single.body, {
      'branch_id': SeedIds.zamalek,
      'device_id': 't2',
    });
  });

  testWidgets("a manager who may not read the shop's settings is told who can "
      'give them access', (tester) async {
    final h = await _pump(tester, persona: Persona.manager);
    expect(find.text(h.t('common.restrictedAsk')), findsOneWidget);
  });

  testWidgets("somebody who isn't the owner sees it and can't switch", (
    tester,
  ) async {
    // Whoever may read the shop's settings opens it; switching is the owner's.
    final h = await _pump(
      tester,
      persona: Persona.manager,
      edit: (server) => server.on('GET', '/authz/me', (req) {
        final held = [...Persona.manager.capabilities, 'org.settings.read'];
        return MockResponse.ok({
          'user_id': req.persona.userId,
          'branch_id': req.q('branch_id'),
          'capabilities': held,
          'everywhere': held,
          'ask_manager': <String>[],
          'limits': <String, Object?>{},
          'owner': false,
          'platform': false,
          'role_kinds': req.persona.roleKinds,
          'epoch': 1,
          'spec_version': 2,
        });
      }),
    );
    expect(_key('plan-owner-only'), findsOneWidget);
    expect(find.text(h.t('plan.pane.switch')), findsNothing);
  });

  testWidgets('a paid shop has nothing to choose', (tester) async {
    await _pump(tester, plan: 'paid');
    expect(_key('plan-paid'), findsOneWidget);
    expect(_key('plan-free'), findsNothing);
  });

  testWidgets('picture: phone ar', (tester) async {
    final h = await _pump(tester, size: DashSize.phone, locale: 'ar');
    await h.shot('plan');
  });
}
