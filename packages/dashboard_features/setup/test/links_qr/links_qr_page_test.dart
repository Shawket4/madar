// Settings › Links & QR codes (SET-LQR-001 – 008): one page for the links
// page, the menu without prices and every QR code, a tab each; the old
// addresses redirecting here, the one settings entry,
// what each plan sees, and what resting on its entry warms.
import 'dart:convert';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/brand_appearance/settings_shell.dart';
import 'package:dashboard_setup/src/links/links_page.dart';
import 'package:dashboard_setup/src/links_qr/links_qr_page.dart';
import 'package:dashboard_setup/src/qr/codes_section.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../qr/qr_support.dart';
import '../support.dart' show grantOnly, pumpSetup;

const _links = ValueKey('links-qr-links');
const _menu = ValueKey('links-qr-menu');
const _codes = ValueKey('links-qr-codes');

void main() {
  Finder tab(String text) => inPage(
    find.descendant(
      of: find.byWidgetPredicate((w) => w is DashPageTabs),
      matching: find.text(text),
    ),
  );

  testWidgets('three tabs in setup order, each its own section, in the '
      'address', (tester) async {
    final h = await pumpQr(tester, tab: null);
    expect(inPage(find.text(h.t('linksQr.title'))), findsOneWidget);
    expect(inPage(find.text(h.t('linksQr.desc'))), findsOneWidget);
    expect(find.byType(LinksEditor), findsOneWidget);
    expect(find.byKey(_menu), findsNothing);
    expect(find.byKey(_codes), findsNothing);
    await h.tap(tab(h.t('linksQr.jump.menu')));
    expect(h.location.queryParameters['tab'], 'menu');
    expect(find.byKey(const ValueKey('menu-display-section')), findsOneWidget);
    expect(find.byKey(_links), findsNothing);
    await h.tap(tab(h.t('linksQr.jump.codes')));
    expect(h.location.queryParameters['tab'], 'codes');
    expect(find.byType(QrCodesSection), findsOneWidget);
  });

  testWidgets('an older link says ?section=', (tester) async {
    await pumpQr(tester, tab: null, query: '?section=codes');
    expect(find.byKey(_codes), findsOneWidget);
  });

  testWidgets("who can't open the business's settings gets the codes only", (
    tester,
  ) async {
    final m = setupMockServer();
    grantOnly(m.server, const ['orders.read', 'branches.read']);
    final h = await pumpQr(tester, tab: null, backend: m);
    expect(find.byKey(_codes), findsOneWidget);
    expect(tab(h.t('linksQr.jump.links')), findsNothing);
    expect(h.server.callsTo('/orgs/{id}/links-page'), isEmpty);
    expect(h.server.callsTo('/orgs/{id}/links-page/menu-display'), isEmpty);
  });

  testWidgets('SET-LQR-004 the old addresses land here: Links page on the '
      'page, the QR pages on the codes', (tester) async {
    final h = await pumpQr(tester, tab: null);
    await h.go('/settings/links');
    expect(h.location.path, '/settings/links-qr');
    expect(find.byKey(_links), findsOneWidget);
    for (final old in ['/settings/qr', '/qr']) {
      await h.go('/settings/brand');
      await h.go(old);
      expect(h.location.path, '/settings/links-qr', reason: old);
      expect(find.byKey(_codes), findsOneWidget, reason: old);
    }
  });

  testWidgets('SET-LQR-005 one settings entry, "Links & QR codes", in Ways '
      'to sell, on every plan; the two it replaced are gone', (tester) async {
    for (final free in [false, true]) {
      final h = await pumpQr(tester, overrides: [if (free) freePlan]);
      final groups = SettingsShell.groupsFor(
        h.container.read(authzProvider),
        h.container.read(orgModulesProvider),
        features: h.container.read(planFeaturesProvider),
      );
      final all = [
        for (final g in groups)
          for (final i in g.items) i.to,
      ];
      expect(
        all.where((p) => p == '/settings/links-qr'),
        hasLength(1),
        reason: free ? 'Free' : 'paid',
      );
      expect(all, isNot(contains('/settings/links')));
      expect(all, isNot(contains('/settings/qr')));
      final group = groups.firstWhere(
        (g) => g.items.any((i) => i.to == '/settings/links-qr'),
      );
      expect(group.labelKey, 'settings.groupChannels');
      final entry = group.items.firstWhere((i) => i.to == '/settings/links-qr');
      expect(entry.labelKey, 'settings.linksAndQr');
      expect(entry.icon, 'qrcode');
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('settings-rail')),
          matching: find.text(h.t('settings.linksAndQr')),
        ),
        findsOneWidget,
      );
      // Ungated: the plan has the page, module `pos`.
      expect(featureOfPath('/settings/links-qr'), isNull);
      expect(moduleOfPath('/settings/links-qr'), 'pos');
    }
  });

  testWidgets('SET-LQR-006 Free: the page opens; the links page is locked '
      'and never read; the menu is usable; the paid codes are locked', (
    tester,
  ) async {
    final h = await pumpQr(tester, tab: null, overrides: [freePlan]);
    expect(find.byKey(const ValueKey('paid-lock-branding')), findsOneWidget);
    await h.tap(tab(h.t('linksQr.jump.menu')));
    expect(find.byKey(const ValueKey('menu-display-section')), findsOneWidget);
    await h.tap(tab(h.t('linksQr.jump.codes')));
    expect(find.byKey(const ValueKey('paid-lock-online')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('qr-kind-orgMenuDisplay')),
      findsOneWidget,
    );
    expect(h.server.callsTo('/orgs/{id}/links-page'), isEmpty);
    expect(h.server.callsTo('/public/orgs/links'), isEmpty);
    expect(h.server.callsTo(QrRoutes.tables), isEmpty);
  });

  for (final (free, address) in [
    (false, true),
    (false, false),
    (true, false),
  ]) {
    final plan = free ? 'Free' : (address ? 'paid' : 'paid, no address');
    testWidgets('SET-LQR-007 SET-SHL-013 resting on the entry warms the '
        'editors\' reads, the tables and the output sample under the output '
        'this device remembers; opening asks nothing more '
        '($plan)', (tester) async {
      const output = QrOutput(unbranded: true, centreLogo: false, dpi: 300);
      final m = setupMockServer();
      if (!address) {
        // A paid shop without its own address: no links page code.
        m.db['orgs'].update(SeedIds.sabahOrg, {'custom_branding': false});
      }
      final h = await pumpSetup(
        server: m.server,
        db: m.db,
        tester,
        // A pane every plan has (Brand is paid).
        path: '/settings/payment-methods${atBranch(SeedIds.heliopolis)}',
        prefs: {qrOutputPrefKey(SeedIds.sabahOrg): jsonEncode(output.toJson())},
        overrides: [if (free) freePlan],
      );
      final entry = find.descendant(
        of: find.byKey(const ValueKey('settings-rail')),
        matching: find.text(h.t('settings.linksAndQr')),
      );
      final mark = h.server.calls.length;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(entry));
      await h.settle();
      await mouse.moveTo(Offset.zero);
      final warmed = [
        for (final c in h.server.calls.skip(mark)) '${c.method} ${c.template}',
      ];
      expect(warmed, contains('GET /orgs/{id}/links-page/menu-display'));
      expect(
        warmed.contains('GET /orgs/{id}/links-page'),
        !free,
        reason: 'the links page is read on a plan with branding only',
      );
      expect(warmed.contains('GET ${QrRoutes.tables}'), !free);
      // The sample, exactly as the panel reads it: the shop's main code (its
      // links page where it has an address, else the menu) at 150 DPI under
      // the remembered output. No other code.
      expect(
        [for (final c in h.server.callsTo(QrRoutes.linksQr)) queryOf(c)],
        [
          {
            'unbranded': 'true',
            'centre_logo': 'false',
            'dpi': '150',
            if (!address) 'target': 'menu_display',
          },
        ],
      );

      final opened = h.server.calls.length;
      await h.tap(entry);
      expect(h.location.path, '/settings/links-qr');
      expect(
        [
          for (final c in h.server.calls.skip(opened))
            if (c.method == 'GET') c.template,
        ],
        isEmpty,
        reason: 'a warmed page asks nothing on open',
      );
      await h.tap(tab(h.t('linksQr.jump.codes')));
      expect(find.byKey(const ValueKey('qr-sample')), findsOneWidget);
    });
  }

  testWidgets('SET-LQR-008 no org in scope: "Select an organization", '
      'nothing asked', (tester) async {
    final h = await pumpQr(tester, persona: Persona.platform, pickOrg: false);
    h.allowUnmatched = true;
    expect(inPage(find.text(h.t('branches.pickOrg'))), findsOneWidget);
    expect(find.byKey(_links), findsNothing);
    expect(h.server.callsTo('/orgs/{id}/links-page'), isEmpty);
    expect(h.server.callsTo(QrRoutes.linksQr), isEmpty);
  });
}
