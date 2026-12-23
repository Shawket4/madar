// The settings shell and the area-wide rules (SET-SHL-001 … 021), driven
// through the app shell on the mock server. Panes other units own are only
// opened here, never changed.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/brand_appearance/brand_page.dart';
import 'package:dashboard_setup/src/brand_appearance/settings_shell.dart';
import 'package:dashboard_setup/src/mock/payment_methods_mock.dart'
    show PmRoutes;
import 'package:dashboard_setup/src/payment_methods/payment_method_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'support.dart';

Finder _rail() => inShell(byKey('settings-rail'));
Finder _inRail(Finder f) => find.descendant(of: _rail(), matching: f);
Finder _picker() => inShell(byKey('settings-picker'));

/// The rail's entries, in order, with whether each is the active one.
List<(String, bool)> _entries(WidgetTester tester) => [
  for (final p in tester.widgetList<DashPressable>(
    _inRail(find.byType(DashPressable)),
  ))
    (p.semanticLabel!, p.selected ?? false),
];

String? _active(WidgetTester tester) {
  for (final (label, on) in _entries(tester)) {
    if (on) return label;
  }
  return null;
}

final String _helio = '?branchId=${SeedIds.heliopolis}';

const List<String> _ownerPanes = [
  'Appearance',
  'Brand',
  'Delivery',
  // Without a zone every outside address is out of range.
  'Delivery zones',
  'Bookings',
  'Loyalty',
  // One pane for the links page, the menu and every code (2026-11-06).
  'Links & QR codes',
  'Combos and deals',
  'Payment methods',
  'Staff drinks',
  "Who's serving",
  // Release C (kitchen auto-print) and Release D (till report after close).
  'Printing',
  'Tills',
  'Stations',
  'Order routing',
  'Integrations',
];

void main() {
  group('the shell', () {
    testWidgets('SET-SHL-001 one shell: the page title "Settings", the list, '
        'the pane beside it', (tester) async {
      final h = await pumpBrand(tester);
      expect(inShell(find.text('Settings')), findsWidgets);
      expect(_rail(), findsOneWidget);
      expect(find.byType(BrandPage), findsOneWidget);
      final rail = tester.getTopRight(_rail());
      final pane = tester.getTopLeft(find.byType(BrandPage));
      expect(pane.dx, greaterThan(rail.dx), reason: 'the pane is beside it');
      expect(tester.getSize(_rail()).width, SettingsShell.railWidth);
      expect(h.location.path, brandPath);
    });

    testWidgets('SET-SHL-002 the active entry: Appearance only on the index; '
        'another on its path or below it', (tester) async {
      final h = await pumpBrand(tester, path: appearancePath);
      expect(_active(tester), 'Appearance');
      await h.go(brandPath);
      expect(_active(tester), 'Brand');
      await h.go('/settings/payment-methods?edit=new');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle();
      expect(_active(tester), 'Payment methods');
      final qr = settingsNav
          .expand((g) => g.items)
          .firstWhere((i) => i.to == '/settings/links-qr');
      final home = settingsNav.first.items.first;
      expect(SettingsShell.isActive(qr, '/settings/links-qr/print'), isTrue);
      expect(SettingsShell.isActive(qr, '/settings/links-qrx'), isFalse);
      expect(SettingsShell.isActive(home, '/settings/'), isTrue);
      expect(SettingsShell.isActive(home, '/settings/brand'), isFalse);
    });

    testWidgets('SET-SHL-002 the rail is sticky: it stays in view while a '
        'long pane scrolls, and still opens panes', (tester) async {
      final h = await pumpBrand(tester);
      final start = tester.getTopLeft(_rail()).dy;
      final scroll = tester
          .widgetList<Scrollable>(
            find.ancestor(
              of: find.byType(BrandPage),
              matching: find.byType(Scrollable),
            ),
          )
          .firstWhere((s) => s.axisDirection == AxisDirection.down);
      final state = tester.state<ScrollableState>(find.byWidget(scroll));
      state.position.jumpTo(600);
      await h.settle();
      final viewTop = tester.getTopLeft(find.byWidget(scroll)).dy;
      final now = tester.getTopLeft(_rail()).dy;
      expect(now, closeTo(viewTop + 16, 1));
      expect(now, lessThan(start));
      state.position.jumpTo(state.position.maxScrollExtent);
      await h.settle();
      final bottom = tester.getBottomLeft(_rail()).dy;
      final paneBottom = tester.getBottomLeft(find.byType(BrandPage)).dy;
      expect(
        bottom,
        lessThanOrEqualTo(paneBottom + 1),
        reason: 'never past the end of the pane',
      );
      await h.tap(_inRail(find.text('Appearance')));
      expect(h.location.path, appearancePath);
    });

    testWidgets('SET-SHL-004 SET-SHL-005 a Dawam-only org sees Appearance '
        'alone, under its own group only', (tester) async {
      await pumpBrand(tester, path: appearancePath, persona: Persona.dawamOnly);
      expect(_entries(tester), [('Appearance', true)]);
      expect(_inRail(find.text('THIS APP')), findsOneWidget);
      expect(_inRail(find.text('WAYS TO SELL')), findsNothing);
      expect(_inRail(find.text('SYSTEM')), findsNothing);
    });

    testWidgets('SET-SHL-006 narrow: a picker above the pane, named "Settings '
        'section", showing the current pane; picking navigates', (
      tester,
    ) async {
      final h = await pumpBrand(tester, size: DashSize.phone);
      expect(_rail(), findsNothing);
      final select = tester.widget<DashSelect<String>>(_picker());
      expect(select.semanticLabel, 'Settings section');
      expect(select.value, brandPath);
      expect(select.options.map((o) => o.label), _ownerPanes);
      expect(select.options.first.icon, 'palette');
      // Grouped under the rail's group labels (the web's `SelectLabel`).
      expect(select.options.first.group, h.t('settings.groupThisApp'));
      expect(select.options.map((o) => o.group).toSet().length, greaterThan(1));
      final top = tester.getBottomLeft(_picker()).dy;
      expect(tester.getTopLeft(find.byType(BrandPage)).dy, greaterThan(top));
      await h.tap(_picker());
      await h.tap(find.text('Appearance').last);
      expect(h.location.path, appearancePath);
    });

    testWidgets('SET-SHL-006 from 640 the picker is 320 wide; the rail from '
        '1024', (tester) async {
      final h = await pumpBrand(tester, size: DashSize.phone);
      tester.view.physicalSize = const Size(800, 900) * DashSize.pixelRatio;
      await h.settle();
      expect(tester.getSize(_picker()).width, SettingsShell.pickerWidth);
      tester.view.physicalSize = const Size(1024, 900) * DashSize.pixelRatio;
      await h.settle();
      expect(_rail(), findsOneWidget);
      expect(_picker(), findsNothing);
    });

    testWidgets('SET-SHL-007 a path with no entry: nothing active, the picker '
        'shows "Settings"', (tester) async {
      // A manager on a pane they may not read (it isn't in their list).
      final h = await pumpBrand(
        tester,
        persona: Persona.manager,
        path: '/settings/integrations',
      );
      expect(_active(tester), isNull);
      tester.view.physicalSize = const Size(390, 844) * DashSize.pixelRatio;
      await h.settle();
      final select = tester.widget<DashSelect<String>>(_picker());
      expect(select.value, isNull);
      expect(select.placeholder, 'Settings');
    });
  });

  group('area-wide', () {
    testWidgets('SET-SHL-008 a POS pane typed in a Dawam-only org meets the '
        'module gate; Appearance does not', (tester) async {
      final h = await pumpBrand(tester, persona: Persona.dawamOnly);
      expect(find.text('Not part of this business\'s plan'), findsOneWidget);
      expect(find.text(h.t('dawam.modulePosOff')), findsOneWidget);
      expect(find.byType(BrandPage), findsNothing);
      await h.go(appearancePath);
      expect(find.text('Appearance'), findsWidgets);
    });

    testWidgets('SET-SHL-008 modules read failed: the error with Retry', (
      tester,
    ) async {
      final m = setupMockServer();
      m.server.fail(
        'GET',
        '/orgs/{id}/modules',
        MockResponse.error(500, 'boom'),
        times: null,
      );
      final h = await pumpBrand(tester, backend: m);
      expect(
        find.textContaining(h.t('dawam.modulesLoadError')),
        findsOneWidget,
      );
      expect(find.text('Retry'), findsWidgets);
      expect(find.byType(BrandPage), findsNothing);
    });

    testWidgets('SET-SHL-011 the legacy addresses land on their panes', (
      tester,
    ) async {
      final h = await pumpBrand(tester, path: appearancePath);
      h.allowUnmatched = true;
      const legacy = {
        '/qr': '/settings/links-qr',
        '/settings/qr': '/settings/links-qr',
        '/settings/links': '/settings/links-qr',
        '/settings/who-serving': '/settings/till-rules',
        '/settings/printing': '/settings/till-rules',
        '/settings/tills': '/settings/till-rules',
        '/settings/purchasing': '/settings/stock',
        '/settings/delivery': '/branches',
        '/settings/kitchen-stations': '/branches',
      };
      for (final e in legacy.entries) {
        await h.go(e.key);
        expect(h.location.path, e.value, reason: e.key);
      }
    });

    testWidgets('SET-SHL-012 ?edit=new opens the payment-method editor', (
      tester,
    ) async {
      final h = await pumpBrand(
        tester,
        path: '/settings/payment-methods?edit=new',
      );
      expect(find.byType(PaymentMethodDialog), findsOneWidget);
      expect(h.location.queryParameters['edit'], 'new');
    });

    testWidgets('SET-SHL-013 resting on a rail entry warms its pane; opening '
        'it asks nothing more', (tester) async {
      final h = await pumpBrand(tester, path: appearancePath);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      int lists() => h.server.callsTo(PmRoutes.list, method: 'GET').length;
      expect(lists(), 0);
      final entry = _inRail(find.text('Payment methods'));
      await mouse.moveTo(tester.getCenter(entry));
      await h.settle();
      expect(lists(), 1, reason: 'warmed on intent');
      await h.tap(entry);
      expect(h.location.path, '/settings/payment-methods');
      expect(lists(), 1, reason: 'opened from the cache');
    });

    testWidgets('SET-SHL-013 resting on Brand warms the org read (intent '
        'beyond the web); opening it asks nothing more', (tester) async {
      final h = await pumpBrand(tester, path: appearancePath);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      // The header reads the org too; count from where the page stands.
      int reads() => h.server.callsTo(orgRoute, method: 'GET').length;
      final before = reads();
      final entry = _inRail(find.text('Brand'));
      await mouse.moveTo(tester.getCenter(entry));
      await h.settle();
      expect(reads(), before + 1, reason: 'warmed on intent');
      await h.tap(entry);
      expect(h.location.path, brandPath);
      expect(reads(), before + 1, reason: 'opened from the cache');
    });

    testWidgets('SET-SHL-013 the picker\'s options warm their pane too', (
      tester,
    ) async {
      final h = await pumpBrand(
        tester,
        path: appearancePath,
        size: DashSize.phone,
      );
      int lists() => h.server.callsTo(PmRoutes.list, method: 'GET').length;
      await h.tap(_picker());
      final option = find.text('Payment methods').last;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(option));
      await h.settle();
      expect(lists(), 1, reason: 'warmed on intent');
      await h.tap(option);
      expect(h.location.path, '/settings/payment-methods');
      expect(lists(), 1);
    });

    testWidgets('SET-SHL-019 on "All branches" no stream, nothing live', (
      tester,
    ) async {
      final h = await pumpBrand(tester, path: '/settings/payment-methods');
      expect(h.realtime.current, isNull);
    });

    testWidgets('SET-SHL-018 Escape closes a dialog (Enter submitting forms: '
        'SET-BRD-017)', (tester) async {
      final h = await pumpBrand(
        tester,
        path: '/settings/payment-methods?edit=new',
      );
      expect(find.byType(PaymentMethodDialog), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle();
      expect(find.byType(PaymentMethodDialog), findsNothing);
    });

    testWidgets('SET-SHL-020 no org in scope: Brand asks nothing; Payment '
        'methods says "Select an organization"', (tester) async {
      final h = await pumpBrand(tester, persona: Persona.platform);
      expect(h.server.callsTo(orgRoute, method: 'GET'), isEmpty);
      expect(find.byType(BrandPage), findsOneWidget);
      await h.go('/settings/payment-methods');
      expect(inShell(find.text('Select an organization')), findsOneWidget);
    });
  });
}
