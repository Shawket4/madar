// The "Menu (no prices)" section on Settings › Links (the web's
// `menu-display-section.tsx`, 57f0dc1): on every plan; on Free the links
// page's own sections are locked and nothing behind them is fetched.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show realtimeBusProvider;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashSwitch;
import 'package:dashboard_setup/src/links/links_page.dart';
import 'package:dashboard_setup/src/links/links_providers.dart';
import 'package:dashboard_setup/src/mock/links_mock.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'support.dart';

Future<void> _show(DashHarness h, Finder f) async {
  await h.tester.ensureVisible(f);
  await h.settle();
}

String _text(WidgetTester tester, String key) => tester
    .widget<EditableText>(
      find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byType(EditableText),
      ),
    )
    .controller
    .text;

Finder _keyStarting(String prefix) => find.byWidgetPredicate(
  (w) =>
      w.key is ValueKey<String> &&
      (w.key! as ValueKey<String>).value.startsWith(prefix),
);

void main() {
  testWidgets('its own tab, with its address', (tester) async {
    final h = await pumpLinks(tester, tab: 'menu');
    expect(find.byType(LinksEditor), findsNothing);
    final section = byKey('menu-display-section');
    await _show(h, section);
    expect(section, findsOneWidget);
    expect(
      inKey('menu-display-section', find.text(h.t('menuDisplay.editor.title'))),
      findsOneWidget,
    );
    // Sabah has its own host: the page is its `/menu`.
    expect(
      inKey(
        'menu-display-url',
        find.text('https://sabah-coffee.madar-pos.cloud/menu'),
      ),
      findsOneWidget,
    );
    // On: Open is offered, the off note is not.
    expect(byKey('menu-display-open'), findsOneWidget);
    expect(byKey('menu-display-off-note'), findsNothing);
    expect(gets(h, LinksRoutes.menuDisplay), 1);
  });

  testWidgets('a shop with no host of its own: the generic loyalty host', (
    tester,
  ) async {
    final m = setupMockServer();
    m.db['orgs'].update(SeedIds.sabahOrg, {'custom_branding': false});
    final h = await pumpLinks(tester, tab: 'menu', backend: m);
    await _show(h, byKey('menu-display-url'));
    expect(
      inKey(
        'menu-display-url',
        find.text('https://loyalty.madar-pos.cloud/menu/${SeedIds.sabahOrg}'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('Free: the links page is locked and never fetched; the menu is '
      'usable', (tester) async {
    final h = await pumpLinks(tester, overrides: [freePlan]);
    expect(byKey('paid-lock-branding'), findsOneWidget);
    expect(byKey('links-locked-sections'), findsOneWidget);
    expect(find.text(h.t('links.editor.lockedTitle')), findsOneWidget);
    expect(find.byType(LinksEditor), findsNothing);
    expect(gets(h, LinksRoutes.page), 0);
    expect(gets(h, LinksRoutes.public), 0);
    await h.tap(find.text(h.t('linksQr.jump.menu')));
    expect(byKey('menu-display-section'), findsOneWidget);
    expect(gets(h, LinksRoutes.menuDisplay), 1);
  });

  testWidgets('save sends the switch, trimmed titles and the branch', (
    tester,
  ) async {
    final m = setupMockServer();
    final h = await pumpLinks(
      tester,
      tab: 'menu',
      backend: m,
      overrides: [freePlan],
    );
    final branches = m.db['branches']
        .query(
          filters: {'org_id': SeedIds.sabahOrg, 'is_active': true},
          sort: 'created_at',
        )
        .where((b) => (b['kind'] ?? 'branch') == 'branch')
        .toList();
    final first = branches.first['name']! as String;
    final last = branches.last;

    // The picker starts on the default, named after the first branch.
    expect(
      find.text(
        h.t('menuDisplay.editor.branchDefaultNamed', args: {'name': first}),
      ),
      findsOneWidget,
    );
    expect(_text(tester, 'menu-display-title-en-1'), 'Our menu');

    await h.tap(inKey('menu-display-enabled', find.byType(DashSwitch)));
    await h.enterText(_keyStarting('menu-display-title-en-'), '  Drinks  ');
    await h.enterText(_keyStarting('menu-display-title-ar-'), '');
    await h.tap(byKey('menu-display-branch'));
    await h.tap(find.text(last['name']! as String).last);
    await h.tap(saveButton);
    await h.expectToast(h.t('menuDisplay.editor.saved'));

    final body = lastBody(h, 'PUT', LinksRoutes.menuDisplay);
    expect(body['enabled'], isFalse);
    expect(body['title_en'], 'Drinks');
    expect(body['title_ar'], isNull);
    expect(body['branch_id'], last['id']);
    final row = m.db[menuDisplayTable].get(SeedIds.sabahOrg);
    expect(row['enabled'], isFalse);
    // Saved off: the address says how to open it, and Open is gone.
    await _show(h, byKey('menu-display-url'));
    expect(byKey('menu-display-off-note'), findsOneWidget);
    expect(byKey('menu-display-open'), findsNothing);
    // The links page was never written.
    expect(h.server.callsTo(LinksRoutes.page, method: 'PUT'), isEmpty);
  });

  testWidgets('a title being typed stays when the settings are read again', (
    tester,
  ) async {
    final m = setupMockServer();
    final h = await pumpLinks(
      tester,
      tab: 'menu',
      backend: m,
      overrides: [freePlan],
    );
    await h.enterText(_keyStarting('menu-display-title-en-'), 'Winter menu');
    // A colleague switched it off meanwhile: that shows, and Save doesn't
    // switch it on again.
    m.db[menuDisplayTable].get(SeedIds.sabahOrg)['enabled'] = false;
    h.container.read(realtimeBusProvider).invalidate([
      menuDisplayPath(SeedIds.sabahOrg),
    ]);
    await h.settle();
    expect(byKey('menu-display-off-note'), findsOneWidget);
    await h.tap(saveButton);
    await h.expectToast(h.t('menuDisplay.editor.saved'));
    final body = lastBody(h, 'PUT', LinksRoutes.menuDisplay);
    expect(body['title_en'], 'Winter menu');
    expect(body['enabled'], isFalse);
    expect(saveButton, findsNothing);
  });

  testWidgets('a title changed while the save runs stays, still to be saved', (
    tester,
  ) async {
    final m = setupMockServer();
    final h = await pumpLinks(
      tester,
      tab: 'menu',
      backend: m,
      overrides: [freePlan],
    );
    final title = _keyStarting('menu-display-title-en-');
    await h.enterText(title, 'Winter');
    final gate = h.server.hold('PUT', LinksRoutes.menuDisplay);
    await h.tap(saveButton);
    await h.enterText(title, 'Winter menu');
    gate.release();
    await h.settle();
    await h.flushTimers();
    await h.tap(saveButton);
    await h.settle();
    expect(
      lastBody(h, 'PUT', LinksRoutes.menuDisplay)['title_en'],
      'Winter menu',
    );
    await h.flushTimers();
    expect(saveButton, findsNothing);
  });

  testWidgets('a title over 60 does not type past the limit', (tester) async {
    final h = await pumpLinks(tester, tab: 'menu', overrides: [freePlan]);
    await h.enterText(_keyStarting('menu-display-title-en-'), 'x' * 70);
    expect(_text(tester, 'menu-display-title-en-1'), 'x' * 60);
  });

  testWidgets('QR asks for the menu code; Copy copies the address', (
    tester,
  ) async {
    final h = await pumpLinks(tester, tab: 'menu', overrides: [freePlan]);
    final clip = FakeClipboard(tester);
    await _show(h, byKey('menu-display-copy'));
    await h.tap(byKey('menu-display-copy'));
    expect(clip.text, 'https://sabah-coffee.madar-pos.cloud/menu');
    await h.expectToast(h.t('links.editor.copied'));

    await h.tap(byKey('menu-display-qr'));
    // The page's output switches ride along (today's card by default).
    final call = h.server.callsTo(LinksRoutes.qr, method: 'GET').last;
    expect(queryOf(call), {
      'card': 'true',
      'dpi': '600',
      'target': 'menu_display',
    });
    expect(find.text(h.t('menuDisplay.editor.qrTitle')), findsOneWidget);
    await h.flushTimers();
  });

  testWidgets('a failed read says so and retries', (tester) async {
    final m = setupMockServer();
    m.server.fail(
      'GET',
      LinksRoutes.menuDisplay,
      MockResponse.error(500, 'Database is down'),
    );
    final h = await pumpLinks(
      tester,
      tab: 'menu',
      backend: m,
      overrides: [freePlan],
    );
    expect(byKey('menu-display-error'), findsOneWidget);
    await h.tapText(h.t('common.retry'));
    expect(byKey('menu-display-section'), findsOneWidget);
  });
}
