// The sidebar: what each person sees (capabilities, modules, platform-only,
// set-up-only), which leaf is active, folding past four, parents, the rail.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:madar_dashboard/areas.dart';

import 'support.dart';

Set<String> visibleLeaves(DashHarness h) {
  final v = h.container.read(navLeafVisibleProvider);
  return {
    for (final l in navLeaves())
      if (v(l)) l.to,
  };
}

final Set<String> allLeaves = {for (final l in navLeaves()) l.to};

/// Leaves of a module the shop has not switched on (Release D's factory,
/// payables, accounting, … are opt-in per org): the module gate hides them,
/// whatever the caps say.
Set<String> moduleOff(DashHarness h) {
  final mods = h.container.read(orgModulesProvider);
  return {
    for (final l in navLeaves())
      if (l.module != null && !mods.has(l.module!)) l.to,
  };
}

void main() {
  group('navActive (useIsActive)', () {
    test('ADM-APP-036: home only on home', () {
      expect(navActive('/', '/'), isTrue);
      expect(navActive('/', '/orders'), isFalse);
    });
    test('ADM-APP-036: a page below a leaf keeps it active', () {
      expect(navActive('/menu/items', '/menu/items/abc'), isTrue);
      expect(navActive('/orders', '/orders/'), isTrue);
    });
    test('ADM-APP-036: the most specific leaf wins', () {
      expect(navActive('/rewards', '/rewards/programme'), isFalse);
      expect(navActive('/rewards/programme', '/rewards/programme'), isTrue);
      expect(
        navActive('/inventory/purchasing', '/inventory/payables'),
        isFalse,
      );
      expect(navActive('/settings', '/settings/brand'), isTrue);
    });
  });

  group('who sees what', () {
    testWidgets('ADM-APP-031 ADM-APP-032: owner: everything but '
        'platform-only and a finished set-up', (tester) async {
      final h = await pumpShell(tester);
      expect(
        visibleLeaves(h),
        allLeaves.difference({'/orgs', '/staff/setup', ...moduleOff(h)}),
      );
      expect(navText('Organizations'), findsNothing);
      expect(navText('Orders'), findsOneWidget);
    });

    testWidgets(
      'ADM-APP-032: platform admin with no shop picked: every module, '
      'Organizations',
      (tester) async {
        final h = await pumpShell(tester, persona: Persona.platform);
        expect(visibleLeaves(h), allLeaves.difference({'/staff/setup'}));
      },
    );

    testWidgets('ADM-APP-031: limited: only the pages its capabilities open', (
      tester,
    ) async {
      final h = await pumpShell(tester, persona: Persona.limited);
      expect(visibleLeaves(h), {
        '/', '/orders', '/tills', '/customers', //
        '/menu/items', '/menu/groups', '/offers', '/menu/recipe-setup',
        '/reports/sales', '/reports/profit', '/reports/people', '/basira',
        '/settings', '/branches',
      });
      expect(text('Floor'), findsNothing);
    });

    testWidgets('ADM-APP-031: manager: the registry defaults, nothing '
        'platform-only', (tester) async {
      final h = await pumpShell(tester, persona: Persona.manager);
      final v = visibleLeaves(h);
      final off = moduleOff(h);
      expect(v, containsAll(['/', '/orders', '/floor', '/tills']));
      expect(v, isNot(contains('/orgs')));
      for (final l in navLeaves()) {
        final caps = l.caps;
        // A page whose tabs belong to several modules asks tab by tab.
        final byTab = l.tabs.isNotEmpty && l.module == null;
        if (caps != null && !l.setup && !l.superAdminOnly && !byTab) {
          if (off.contains(l.to)) {
            expect(v.contains(l.to), isFalse, reason: '${l.to}: module off');
            continue;
          }
          expect(v.contains(l.to), caps.any(Persona.manager.can), reason: l.to);
        }
      }
    });

    testWidgets('ADM-APP-083: Dawam-only org: no POS page, the team pages', (
      tester,
    ) async {
      final h = await pumpShell(tester, persona: Persona.dawamOnly);
      final v = visibleLeaves(h);
      for (final l in navLeaves()) {
        if (l.module == 'pos') expect(v, isNot(contains(l.to)), reason: l.to);
      }
      expect(
        v,
        containsAll(['/people', '/staff/attendance', '/reports/people']),
      );
      expect(v, containsAll(['/reports/legal', '/settings', '/branches']));
      expect(text('Orders'), findsNothing);
    });

    testWidgets('ADM-APP-083: modules not known yet: nothing module-tagged '
        'shows', (tester) async {
      final db = MockDb.seeded();
      final server = MockServer(clock: db.clock);
      registerAppMocks(server, db);
      final gate = server.hold('GET', '/orgs/{id}/modules');
      final h = await DashHarness.pump(
        tester,
        areas: dashboardAreas,
        server: server,
        db: db,
        shotArea: 'shell',
      );
      final v = visibleLeaves(h);
      for (final l in navLeaves()) {
        if (l.module != null) expect(v, isNot(contains(l.to)), reason: l.to);
      }
      gate.release();
      await h.settle();
      expect(visibleLeaves(h), contains('/orders'));
    });

    testWidgets(
      'ADM-APP-031: an unfinished Dawam set-up shows Set-up to whoever sets '
      'rules',
      (tester) async {
        final db = MockDb.seeded();
        final server = MockServer(clock: db.clock);
        registerAppMocks(server, db);
        server.on(
          'GET',
          '/staff/work-shifts',
          (req) => MockResponse.ok(const []),
        );
        final h = await DashHarness.pump(
          tester,
          areas: dashboardAreas,
          server: server,
          db: db,
          shotArea: 'shell',
        );
        expect(visibleLeaves(h), contains('/staff/setup'));
      },
    );
  });

  group('the sidebar', () {
    List<String> rows(WidgetTester tester) => [
      for (final w in tester.widgetList<PrefetchOnIntent>(
        find.descendant(
          of: find.byType(DashSidebar),
          matching: find.byType(PrefetchOnIntent),
        ),
      ))
        w.to,
    ];

    testWidgets("ADM-APP-034: each group's everyday pages, the rest under "
        '"N more"; opened below them, folded again, remembered', (
      tester,
    ) async {
      var h = await pumpShell(tester);
      expect(
        rows(tester),
        containsAll([
          '/orders', '/customers', '/offers', '/inventory/counts', //
          '/staff/payroll', '/reports/profit', '/setup',
        ]),
      );
      for (final p in ['/floor', '/bookings', '/reports/legal', '/basira']) {
        expect(rows(tester), isNot(contains(p)));
      }
      expect(labelled('Reports: 4 more'), findsOneWidget);
      expect(labelled(RegExp('^(Home|Staff|Shop):')), findsNothing);
      await h.shot('frame/sidebar');

      await h.tap(labelled('Sell: 2 more'));
      expect(rows(tester).skip(1).take(5), [
        '/orders', '/tills', '/customers', '/floor', '/bookings', //
      ]);
      expect(rows(tester), isNot(contains('/inventory/transfers')));
      expect(h.prefs.values[navOpenPrefKey], '["nav.sell"]');
      h = await pumpShell(tester, prefs: Map.of(h.prefs.values));
      expect(rows(tester), contains('/bookings'));
      await h.tap(labelled('Sell: Show less'));
      expect(rows(tester), isNot(contains('/bookings')));
      // A kept value that is no list folds everything instead of failing.
      await pumpShell(tester, prefs: {navOpenPrefKey: '{broken'});
      expect(rows(tester), isNot(contains('/floor')));
    });

    testWidgets('ADM-APP-034: the page on screen shows when its group is '
        'folded; one page left over shows too', (tester) async {
      await pumpShell(tester, path: '/reports/legal');
      expect(rows(tester), contains('/reports/legal'));
      expect(rows(tester), isNot(contains('/basira')));
      expect(labelled('Reports: 3 more'), findsOneWidget);
      await pumpShell(tester, path: '/floor');
      expect(rows(tester), containsAll(['/floor', '/bookings']));
      expect(labelled(RegExp('^Sell:')), findsNothing);
    });

    testWidgets('Rewards by Madar opens its own site, from the sidebar and '
        'the palette', (tester) async {
      final h = await pumpShell(tester);
      await h.tap(navText('Rewards by Madar'));
      expect(h.location.path, '/');
      expect(h.openedLinks.single.host, 'rewards.madar-pos.cloud');
    });

    testWidgets('Arabic: the button speaks Arabic; tills and work shifts are '
        'two words', (tester) async {
      final h = await pumpShell(tester, locale: 'ar');
      expect(navText('خزن الكاشير'), findsWidgets);
      expect(navText('الورديات'), findsNothing);
      await h.shot('frame/sidebar');
      await h.tap(labelled(RegExp(r'أخرى$')).first);
      expect(labelled(RegExp(r'عرض أقل$')), findsOneWidget);
    });

    testWidgets('ADM-APP-037: a leaf navigates', (tester) async {
      final h = await pumpShell(tester);
      await h.tapText('Tills');
      expect(h.location.path, '/tills');
    });

    testWidgets('ADM-APP-027 ADM-APP-038: the rail: folds to icons, '
        'remembered, the folded pages one press away', (tester) async {
      final h = await pumpShell(tester);
      await h.tap(labelled('Toggle Sidebar'));
      expect(h.prefs.values[sidebarPrefKey], 'true');
      expect(navText('Orders'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(DashSidebar),
          matching: labelled('Orders'),
        ),
        findsOneWidget,
      );
      // On the rail the button is its chevron, named with its group.
      expect(find.byTooltip('Stock: 2 more'), findsOneWidget);
      await h.shot('frame/rail');
      await h.tap(labelled('Stock: 2 more'));
      expect(rows(tester), contains('/inventory/transfers'));
      expect(h.container.read(sidebarCollapsedProvider), isTrue);
    });

    testWidgets('ADM-APP-036: a deep link brings its row into sight', (
      tester,
    ) async {
      ScrollPosition sidebarScroll() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(DashSidebar),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      await pumpShell(tester, path: '/setup');
      final box = tester.getRect(find.byType(DashSidebar));
      expect(sidebarScroll().pixels, greaterThan(0));
      final row = tester.getRect(navText('Shop health').first);
      expect(row.bottom, lessThanOrEqualTo(box.bottom));
      expect(row.top, greaterThanOrEqualTo(box.top));
    });

    testWidgets('ADM-APP-037: a row in view stays put when it is opened', (
      tester,
    ) async {
      ScrollPosition sidebarScroll() => tester
          .state<ScrollableState>(
            find
                .descendant(
                  of: find.byType(DashSidebar),
                  matching: find.byType(Scrollable),
                )
                .first,
          )
          .position;
      final h = await pumpShell(tester);
      expect(sidebarScroll().pixels, 0);
      // A leaf drawn whole in the lower half: centring it would scroll.
      final box = tester.getRect(find.byType(DashSidebar));
      final leaf = navLeaves().firstWhere((l) {
        final f = navText(l.fallback);
        if (f.evaluate().length != 1) return false;
        final r = tester.getRect(f);
        return r.center.dy > box.center.dy && r.bottom < box.bottom;
      });
      // A real tap (the harness's tap scrolls its target to the top first).
      await tester.tap(navText(leaf.fallback));
      await h.settle();
      expect(h.location.path, leaf.to);
      expect(sidebarScroll().pixels, 0);
    });

    testWidgets('ADM-APP-027: the rail is restored from preferences', (
      tester,
    ) async {
      final h = await pumpShell(tester, prefs: {sidebarPrefKey: 'true'});
      expect(h.container.read(sidebarCollapsedProvider), isTrue);
      expect(navText('Orders'), findsNothing);
    });

    testWidgets('ADM-APP-027: Ctrl/Cmd+B and the thin edge fold and unfold '
        'it, remembered', (tester) async {
      final h = await pumpShell(tester);
      Future<void> ctrlB() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await h.settle();
      }

      await ctrlB();
      expect(h.container.read(sidebarCollapsedProvider), isTrue);
      expect(h.prefs.values[sidebarPrefKey], 'true');
      await ctrlB();
      expect(h.container.read(sidebarCollapsedProvider), isFalse);
      // Unfolded is the default: the pref is cleared.
      expect(h.prefs.values[sidebarPrefKey], isNull);
      // The edge along the sidebar (the header's button comes first).
      await h.tap(labelled('Toggle Sidebar').last);
      expect(h.container.read(sidebarCollapsedProvider), isTrue);
      await h.tap(labelled('Toggle Sidebar').last);
      expect(h.container.read(sidebarCollapsedProvider), isFalse);
    });

    // The shop's logo is off by the owner's call (kShopLogoInSidebar); this
    // pins whichever way the flag points.
    testWidgets('ADM-APP-033: a shop on its own branding wears its logo', (
      tester,
    ) async {
      const logo = 'https://cdn.madar.test/sabah-logo.png';
      final h = await pumpShell(tester);
      h.db!['orgs'].update(SeedIds.sabahOrg, {'logo_url': logo});
      h.container.invalidate(publicBrandProvider);
      await h.settle();
      final image = find.descendant(
        of: find.byType(DashSidebar),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Image &&
              w.image is NetworkImage &&
              (w.image as NetworkImage).url == logo,
        ),
      );
      expect(image, kShopLogoInSidebar ? findsOneWidget : findsNothing);
      expect(
        find.descendant(
          of: find.byType(DashSidebar),
          matching: labelled(kShopLogoInSidebar ? 'Sabah Coffee' : 'Madar'),
        ),
        findsOneWidget,
      );
      // Off the branding tier: Madar's own mark.
      h.db!['orgs'].update(SeedIds.sabahOrg, {'custom_branding': false});
      h.container.invalidate(publicBrandProvider);
      await h.settle();
      expect(image, findsNothing);
    });
  });
}
