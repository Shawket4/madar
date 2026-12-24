// `/branches`: the list, New, the export, and the old addresses it answers.
import 'package:dashboard_core/dashboard_core.dart' show Cap;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

void main() {
  testWidgets('one read; branches, then warehouses, then factories; no tiles', (
    tester,
  ) async {
    final b = AdminBackend();
    b.addLocation(name: 'Aaa Store');
    await pumpAdmin(tester, '/branches', backend: b);
    expect(b.server.callsTo('/branches', method: 'GET'), hasLength(1));
    expect(find.byType(DashStatCard), findsNothing);
    expect(find.text('Your branches, warehouses and factories'), findsOne);
    expect(
      tester.getTopLeft(find.text('Aaa Store')).dy,
      greaterThan(tester.getTopLeft(find.text('Zamalek')).dy),
    );
    expect(find.text('Warehouse'), findsOne);
  });

  testWidgets('search finds a name, an address or a phone; it comes back with '
      'the page', (tester) async {
    final h = await pumpAdmin(tester, '/branches');
    final box = find.byType(DashSearchInput);
    await h.enterText(box, 'maadi');
    expect(find.text('Maadi'), findsWidgets);
    expect(find.text('Zamalek'), findsNothing);
    await h.tap(find.text('Maadi').first);
    expect(h.location.path, startsWith('/branches/'));
    await h.tap(labelled('Back to Branches'));
    expect(h.location.path, '/branches');
    expect(tester.widget<DashSearchInput>(box).value, 'maadi');
  });

  testWidgets('New branch: a type, a name, an address; its page opens', (
    tester,
  ) async {
    final b = AdminBackend();
    final h = await pumpAdmin(tester, '/branches', backend: b);
    await h.tapText('New branch');
    expect(h.location.queryParameters, {'new': 'branch'});
    await h.tap(top('Create'));
    expect(find.text('This field is required'), findsOne);
    await h.enterText(byKey('new-branch-name'), ' Shorouk ');
    await h.tap(top('Create'));
    await h.expectToast('Shorouk added');
    final sent = b.sent('/branches', method: 'POST');
    expect(sent['name'], 'Shorouk');
    expect(sent['kind'], 'branch');
    expect(sent, isNot(contains('timezone')));
    final id = b.branch('Shorouk')['id'];
    expect(h.location.path, '/branches/$id', reason: '${b.branch('Shorouk')}');
    expect(find.text('Shorouk'), findsWidgets);
  });

  testWidgets('Cancel takes ?new= out of the address', (tester) async {
    final h = await pumpAdmin(tester, '/branches?new=warehouse');
    expect(find.textContaining('Holds stock and sends it'), findsOne);
    await h.tap(top('Cancel'));
    expect(h.location.toString(), '/branches');
  });

  testWidgets('someone who only looks: no New', (tester) async {
    await pumpAdmin(tester, '/branches?new=branch', persona: Persona.manager);
    expect(find.text('New branch'), findsNothing);
  });

  testWidgets('App versions is the branch editor\'s: a manager is not offered '
      'it', (tester) async {
    await pumpAdmin(
      tester,
      '/branches?versions=true',
      persona: Persona.manager,
    );
    expect(find.text('Zamalek'), findsWidgets);
    expect(labelled('More actions'), findsNothing);
    expect(find.textContaining('which ones need an update'), findsNothing);
  });

  testWidgets('New branch and Delete each follow their own right', (
    tester,
  ) async {
    final b = AdminBackend();
    const missing = {Cap.branchesCreate, Cap.branchesDelete};
    b.server.on(
      'GET',
      '/authz/me',
      (req) => MockResponse.ok({
        'user_id': Persona.owner.userId,
        'capabilities': [
          for (final c in Persona.owner.capabilities)
            if (!missing.contains(c)) c,
        ],
        'ask_manager': <String>[],
        'limits': <String, Object>{},
        'owner': false,
        'platform': false,
        'role_kinds': ['org_admin'],
        'epoch': 1,
        'spec_version': 2,
      }),
    );
    final h = await pumpAdmin(tester, '/branches', backend: b);
    expect(find.text('New branch'), findsNothing);
    await h.tap(find.text('Maadi').first);
    await h.tap(labelled('More actions'));
    expect(find.text('App versions'), findsOne);
    expect(find.text('Delete'), findsNothing);
  });

  testWidgets('an old address with no branch picked: the list, whose branches '
      'open on that tab', (tester) async {
    final h = await pumpAdmin(tester, '/devices');
    expect(h.location.path, '/branches');
    expect(h.location.queryParameters['tab'], 'devices');
    await h.tap(find.text('Maadi').first);
    expect(h.location.toString(), '/branches/${SeedIds.maadi}?tab=devices');
  });

  testWidgets('a shop with one branch goes straight to it', (tester) async {
    final b = AdminBackend();
    for (final r in b.db['branches'].rows) {
      if (r['org_id'] == SeedIds.sabahOrg && r['name'] != 'Maadi') {
        r['is_active'] = false;
      }
    }
    final h = await pumpAdmin(tester, '/branches?tab=devices', backend: b);
    expect(h.location.toString(), '/branches/${SeedIds.maadi}?tab=devices');
  });

  testWidgets('App versions: a panel the address holds, with its filters', (
    tester,
  ) async {
    final h = await pumpAdmin(tester, '/branches');
    await act(h, 'More actions', 'App versions');
    expect(h.location.queryParameters['versions'], 'true');
    expect(find.textContaining('which ones need an update'), findsOne);
    await h.tap(byKey('clients-legacy-only'));
    expect(h.location.queryParameters['old'], 'true');
    await h.tap(labelled('Close').last);
    expect(h.location.toString(), '/branches');
  });

  testWidgets('a failed read says so, with Retry', (tester) async {
    final b = AdminBackend();
    b.server.fail(
      'GET',
      '/branches',
      MockResponse.error(500, 'Database error: down'),
    );
    final h = await pumpAdmin(tester, '/branches', backend: b);
    await h.tap(find.text('Retry').first);
    expect(find.text('Zamalek'), findsOne);
  });

  testWidgets('a platform admin with no shop picked is asked for one', (
    tester,
  ) async {
    await pumpAdmin(tester, '/branches', persona: Persona.platform);
    expect(find.text('Select an organization'), findsOne);
  });

  for (final (size, lang) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
    (DashSize.tablet, 'en'),
  ]) {
    testWidgets('looks right ${size.name} $lang', (tester) async {
      final b = AdminBackend()..addLocation();
      final h = await pumpAdmin(
        tester,
        '/branches',
        size: size,
        locale: lang,
        backend: b,
      );
      expect(find.byType(DashDataTable<Never>), findsNothing);
      await h.shot('branches/list');
    });
  }
}
