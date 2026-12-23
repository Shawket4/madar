// The Organizations page (ADM-ORG-001..024): the list, its stats, search,
// columns, pages, export, delete, the editor in the address, and its
// loading / empty / error / refused states, driven through the real shell on
// the mock server.
import 'package:dashboard_admin/src/area_seed.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

DashButton _button(WidgetTester tester, String label) => tester.widget(
  find.byWidgetPredicate((w) => w is DashButton && w.label == label),
);

Finder _inSidebar(String s) =>
    find.descendant(of: find.byType(DashSidebar), matching: find.text(s));

/// Scrolls the sidebar (it builds lazily) until [label] shows.
Future<void> _scrollSidebarTo(DashHarness h, String label) =>
    h.scrollUntilVisible(
      _inSidebar(label),
      delta: 120,
      scrollable: find
          .descendant(
            of: find.byType(DashSidebar),
            matching: find.byType(Scrollable),
          )
          .first,
    );

Finder _inConfirm(String text) => find.descendant(
  of: find.byType(DashConfirmDialog),
  matching: find.text(text),
);

void main() {
  group('the list', () {
    testWidgets('ADM-ORG-001 the sidebar and the palette offer Organizations '
        'to a platform admin', (tester) async {
      final h = await pumpOrgs(tester);
      await _scrollSidebarTo(h, 'Organizations');
      expect(_inSidebar('Organizations'), findsOneWidget);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await h.settle();
      expect(find.byType(DashCommandPalette), findsOneWidget);
      await h.enterText(find.byType(DashCommandPalette), 'Organ');
      expect(
        find.descendant(
          of: find.byType(DashCommandPalette),
          matching: find.text('Organizations'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ADM-ORG-001 an owner is not offered Organizations', (
      tester,
    ) async {
      final h = await pumpOrgs(tester, persona: Persona.owner);
      // Branches follows Organizations in the Admin group.
      await _scrollSidebarTo(h, 'Branches');
      expect(_inSidebar('Branches'), findsOneWidget);
      expect(_inSidebar('Organizations'), findsNothing);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await h.settle();
      await h.enterText(find.byType(DashCommandPalette), 'Organ');
      expect(
        find.descendant(
          of: find.byType(DashCommandPalette),
          matching: find.text('Organizations'),
        ),
        findsNothing,
      );
    });

    testWidgets('ADM-ORG-002 the header: title, subtitle, Export and New', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      expect(find.text('Organizations'), findsWidgets);
      expect(
        find.text('Manage all coffee brands and franchises'),
        findsOneWidget,
      );
      expect(find.text('Export'), findsOneWidget);
      expect(find.text('New organization'), findsOneWidget);
      expect(h.t('orgs.subtitle'), 'Manage all coffee brands and franchises');
    });

    testWidgets('ADM-ORG-003 every organization loads, the switched-off one '
        'too', (tester) async {
      final h = await pumpOrgs(tester);
      final reads = h.server.callsTo('/orgs', method: 'GET');
      expect(reads, isNotEmpty);
      expect(reads.every((c) => c.status == 200), isTrue);
      for (final name in [
        'Layali Bistro',
        'Nakhla Bakery',
        'Qahwa Corner',
        'Sabah Coffee',
      ]) {
        expect(find.text(name), findsOneWidget, reason: name);
      }
    });

    testWidgets('ADM-ORG-006 the Name cell: the logo or the first two '
        'letters, the name, the slug', (tester) async {
      final s = orgsServer();
      s.db['orgs'].update(SeedIds.sabahOrg, {
        'logo_url': 'data:image/png;base64,${base64Png()}',
      });
      await pumpOrgs(tester, server: s.server, db: s.db);
      expect(find.text('LA'), findsOneWidget);
      expect(find.text('QA'), findsOneWidget);
      expect(find.text('SA'), findsNothing, reason: 'Sabah shows its logo');
      expect(find.byType(Image), findsWidgets);
      expect(find.text('layali-bistro'), findsOneWidget);
      expect(find.text('sabah-coffee'), findsOneWidget);
    });

    testWidgets('ADM-ORG-007 / 008 / 009 / 010 currency badge, tax rate, '
        'custom branding and status', (tester) async {
      final s = orgsServer();
      s.db['orgs'].update(AdminSeed.layaliOrg, {
        'tax_rate': 0.145,
        'currency_code': 'USD',
      });
      await pumpOrgs(tester, server: s.server, db: s.db);
      expect(
        find.descendant(of: find.byType(DashBadge), matching: textHas('USD')),
        findsOneWidget,
      );
      // Mono badges isolate their text (LTR inside Arabic).
      expect(
        find.descendant(of: find.byType(DashBadge), matching: textHas('EGP')),
        findsNWidgets(3),
      );
      expect(textHas('14.5%'), findsOneWidget);
      expect(textHas('14%'), findsNWidgets(3));
      expect(find.text('Paid'), findsNWidgets(4));
      // Sabah is on the branding tier; the others are not.
      expect(
        find.descendant(
          of: find.byType(DashStatusPill),
          matching: find.text('On'),
        ),
        findsOneWidget,
      );
      expect(find.text('Off'), findsNWidgets(3));
      expect(
        find.descendant(
          of: find.byType(DashStatusPill),
          matching: find.text('Active'),
        ),
        findsNWidgets(3),
      );
      expect(
        find.descendant(
          of: find.byType(DashStatusPill),
          matching: find.text('Inactive'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('ADM-ORG-011 search reads the name, the short name and the '
        'currency; it is there after another page', (tester) async {
      final s = orgsServer();
      s.db['orgs'].update(AdminSeed.qahwaOrg, {'currency_code': 'SAR'});
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      final search = find.byType(DashSearchInput);
      for (final (typed, found, gone) in [
        ('nakhla', 'Nakhla Bakery', 'Sabah Coffee'),
        ('sar', 'Qahwa Corner', 'Layali Bistro'),
        ('i-bistro', 'Layali Bistro', 'Nakhla Bakery'),
      ]) {
        await h.enterText(search, typed);
        expect(find.text(found), findsOneWidget, reason: typed);
        expect(find.text(gone), findsNothing, reason: typed);
      }
      await h.go('/branches');
      await h.go('/orgs');
      expect(find.text('Layali Bistro'), findsOneWidget);
      expect(find.text('Nakhla Bakery'), findsNothing);
    });

    testWidgets('the plan and how it came to be filter in the address, asked '
        'of the server', (tester) async {
      final s = orgsServer();
      s.db['orgs'].update(AdminSeed.qahwaOrg, {
        'plan': 'free',
        'signup_source': 'self',
      });
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      expect(find.text('Free'), findsOneWidget);
      expect(find.text('Signed up'), findsOneWidget);
      await h.tapKey(const ValueKey('orgs-plan'));
      await h.tap(find.text('Free').hitTestable().last);
      expect(h.location.queryParameters, {'plan': 'free'});
      expect(
        h.server.callsTo('/orgs', method: 'GET').last.query['plan'],
        contains('free'),
      );
      expect(find.text('Qahwa Corner'), findsOneWidget);
      expect(find.text('Layali Bistro'), findsNothing);
      await h.tapKey(const ValueKey('orgs-clear'));
      expect(h.location.queryParameters, isEmpty);
      expect(find.text('Layali Bistro'), findsOneWidget);
    });

    testWidgets('ADM-ORG-012 the Columns menu hides a column', (tester) async {
      final h = await pumpOrgs(tester);
      expect(find.text('CURRENCY'), findsOneWidget);
      await h.tapText('Columns');
      for (final c in [
        'Name',
        'Plan',
        'Currency',
        'Tax rate (%)',
        'Custom branding',
        'Status',
      ]) {
        expect(find.text(c), findsWidgets, reason: c);
      }
      await h.tapText('Currency');
      expect(find.text('CURRENCY'), findsNothing);
      expect(find.text('NAME'), findsOneWidget);
    });

    testWidgets('ADM-ORG-013 ten a page, with Previous / Next', (tester) async {
      final s = orgsServer();
      for (var i = 1; i <= 8; i++) {
        s.db['orgs'].insert(
          Org(
            id: mockUuid('org:extra-$i'),
            name: 'Zahra Bakery $i',
            slug: 'zahra-bakery-$i',
            currencyCode: 'EGP',
            timezone: 'Africa/Cairo',
            taxRate: 0.14,
            taxInclusive: true,
            serviceChargeRate: 0,
            serviceChargeTaxable: true,
            requireTableForOrders: false,
            customBranding: false,
            isActive: true,
            modules: const ['pos'],
            plan: 'paid',
            signupSource: 'admin',
            socialLinks: const {},
          ).toJson(),
        );
      }
      DashHarness.pageSizeForTest = 10;
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      expect(dashPagerPage(tester), 'Page 1 of 2');
      expect(find.text('Zahra Bakery 7'), findsNothing);
      await h.tapLabel('Next');
      expect(dashPagerPage(tester), 'Page 2 of 2');
      expect(find.text('Zahra Bakery 7'), findsOneWidget);
      expect(find.text('Zahra Bakery 8'), findsOneWidget);
      await h.tapLabel('Previous');
      expect(dashPagerPage(tester), 'Page 1 of 2');
    });

    testWidgets('ADM-ORG-017 a phone shows each organization as a card led '
        'by its name', (tester) async {
      final h = await pumpOrgs(tester, size: DashSize.phone);
      expect(find.text('CURRENCY'), findsNothing);
      final card = find.ancestor(
        of: find.text('Layali Bistro'),
        matching: find.byType(DashCard),
      );
      expect(card, findsOneWidget);
      expect(
        find.descendant(of: card, matching: find.text('Currency')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.bySemanticsLabel('Actions for Layali Bistro')),
        findsOneWidget,
      );
      await h.tap(find.text('Layali Bistro'));
      expect(h.location.queryParameters['edit'], AdminSeed.layaliOrg);
      expect(find.text('Edit Organization'), findsOneWidget);
    });
  });

  group('states', () {
    testWidgets('ADM-ORG-014 loading: skeleton rows', (
      tester,
    ) async {
      final s = orgsServer();
      final gate = s.server.hold('GET', '/orgs');
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      expect(find.byType(DashSkeleton), findsAtLeastNWidgets(8));
      expect(find.text('Layali Bistro'), findsNothing);
      gate.release();
      await h.settle();
      expect(find.text('Layali Bistro'), findsOneWidget);
    });

    testWidgets('ADM-ORG-015 error: the words and Retry, which asks again', (
      tester,
    ) async {
      final s = orgsServer();
      final refusal = MockResponse.error(500, 'Internal error');
      // Every read of /orgs fails (the page's and the org picker's: one
      // entry).
      s.server.fail('GET', '/orgs', refusal, times: null);
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('orgs-table')),
          matching: find.text(shown(h, refusal)),
        ),
        findsOneWidget,
      );
      expect(find.text('Layali Bistro'), findsNothing);
      s.server.clearFailures();
      final before = s.server.callsTo('/orgs', method: 'GET').length;
      final gate = s.server.hold('GET', '/orgs');
      await h.tapText('Retry');
      // Retrying: the table's Retry spins.
      expect(
        tester.widget<DashErrorState>(find.byType(DashErrorState)).retrying,
        isTrue,
      );
      gate.release();
      await h.settle();
      expect(
        s.server.callsTo('/orgs', method: 'GET').length,
        before + 1,
        reason: 'Retry asks exactly once more',
      );
      expect(find.text('Layali Bistro'), findsOneWidget);
    });

    testWidgets('ADM-ORG-016 empty: the building and "Organizations you add '
        'appear here"', (tester) async {
      final s = orgsServer();
      s.db['orgs'].clear();
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      expect(find.text('Organizations you add appear here'), findsOneWidget);
      expect(_button(tester, 'Export').onPressed, isNull);
      expect(h.t('orgs.empty'), 'Organizations you add appear here');
    });

    // (divergence, shell contract) The web shows the page frame and the
    // refused list to anyone who types /orgs; the shell's platform-only
    // route shows its Restricted page and asks nothing.
    for (final persona in [
      Persona.owner,
      Persona.manager,
      Persona.limited,
      Persona.dawamOnly,
    ]) {
      testWidgets('ADM-ORG-004 (divergence) refused (${persona.name}): the '
          'Restricted page, no list read, no New', (tester) async {
        final h = await pumpOrgs(tester, persona: persona);
        expect(find.text(h.t('common.restrictedTitle')), findsOneWidget);
        expect(find.byKey(const ValueKey('orgs-new')), findsNothing);
        expect(find.byKey(const ValueKey('orgs-table')), findsNothing);
        expect(h.server.callsTo('/orgs', method: 'GET'), isEmpty);
      });
    }

    testWidgets('ADM-ORG-004 (divergence) refused in Arabic: Restricted in '
        'Arabic', (tester) async {
      final h = await pumpOrgs(tester, persona: Persona.owner, locale: 'ar');
      expect(find.text(h.t('common.restrictedTitle')), findsOneWidget);
    });

    test('ADM-ORG-004 the server still refuses everyone else every /orgs '
        'call', () async {
      for (final persona in [Persona.owner, Persona.manager]) {
        final s = orgsServer(persona: persona);
        for (final r in [
          const ApiRequest(method: 'GET', path: '/orgs'),
          const ApiRequest(method: 'GET', path: '/orgs/templates'),
          const ApiRequest(method: 'POST', path: '/orgs/provision', body: {}),
          ApiRequest(method: 'DELETE', path: '/orgs/${AdminSeed.layaliOrg}'),
          ApiRequest(
            method: 'PATCH',
            path: '/orgs/${AdminSeed.layaliOrg}',
            body: const {'name': 'x'},
          ),
        ]) {
          await expectLater(
            s.server.send(r),
            throwsA(isA<ApiException>().having((e) => e.status, 'status', 403)),
            reason: '${persona.name} ${r.method} ${r.path}',
          );
        }
      }
    });

    testWidgets('ADM-ORG-015 while Retry runs the error stays: never an '
        'empty "no organizations" flash', (tester) async {
      final s = orgsServer();
      s.server.fail(
        'GET',
        '/orgs',
        MockResponse.error(500, 'Internal error'),
        times: null,
      );
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      s.server.clearFailures();
      final gate = s.server.hold('GET', '/orgs');
      await h.tapText('Retry');
      expect(find.text('Internal error'), findsOneWidget);
      expect(find.text('Organizations you add appear here'), findsNothing);
      gate.release();
      await h.settle();
      expect(find.text('Layali Bistro'), findsOneWidget);
    });
  });

  group('row actions', () {
    testWidgets('ADM-ORG-018 a row tap opens the editor through ?edit', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      await h.tapText('Qahwa Corner');
      expect(h.location.queryParameters['edit'], AdminSeed.qahwaOrg);
      expect(find.text('Edit Organization'), findsOneWidget);
    });

    testWidgets('ADM-ORG-018 Enter on a focused row opens it too', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      Focus.of(tester.element(find.text('Nakhla Bakery'))).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await h.settle();
      expect(
        h.location.queryParameters['edit'],
        orgNamed(h.db!, 'Nakhla Bakery').id,
      );
    });

    testWidgets('ADM-ORG-019 Edit opens the editor', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      await rowAct(h, 'Sabah Coffee', 'Edit');
      expect(h.location.queryParameters['edit'], SeedIds.sabahOrg);
      expect(find.text('Edit Organization'), findsOneWidget);
      expect(find.text('Sabah Coffee'), findsWidgets);
    });

    testWidgets('ADM-ORG-020 Delete asks first; Cancel does nothing', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      await rowAct(h, 'Qahwa Corner', 'Delete');
      expect(find.text('Delete Qahwa Corner?'), findsOneWidget);
      expect(
        find.text(
          'Every branch, user and menu under this organization is removed. '
          'This cannot be undone.',
        ),
        findsOneWidget,
      );
      await h.tap(_inConfirm('Cancel'));
      expect(find.byType(DashConfirmDialog), findsNothing);
      expect(h.server.callsTo('/orgs/{id}', method: 'DELETE'), isEmpty);
      expect(find.text('Qahwa Corner'), findsOneWidget);
    });

    testWidgets('ADM-ORG-019 / 020 tablet (1024x768): every row menu stays '
        'on screen', (tester) async {
      await pumpOrgs(tester, size: DashSize.tablet);
      expect(
        find.bySemanticsLabel(RegExp('^Actions for ')).hitTestable(),
        findsNWidgets(4),
      );
    });

    testWidgets('ADM-ORG-021 Delete confirmed: the call, the list again, the '
        'toast', (tester) async {
      final h = await pumpOrgs(tester);
      final before = h.server.callsTo('/orgs', method: 'GET').length;
      await rowAct(h, 'Qahwa Corner', 'Delete');
      await h.tap(_inConfirm('Delete'));
      final call = h.server.callsTo('/orgs/{id}', method: 'DELETE').single;
      expect(call.path, '/orgs/${AdminSeed.qahwaOrg}');
      expect(call.status, 204);
      expect(
        h.server.callsTo('/orgs', method: 'GET').length,
        before + 1,
        reason: 'the one /orgs entry (page and picker) asks once',
      );
      expect(find.text('Qahwa Corner'), findsNothing);
      await h.expectToast('Organization deleted');
    });

    testWidgets('ADM-ORG-021 a refused delete says why and keeps the row', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      final refusal = MockResponse.notFound('Org not found');
      h.server.fail('DELETE', '/orgs/{id}', refusal);
      await rowAct(h, 'Layali Bistro', 'Delete');
      await h.tap(_inConfirm('Delete'));
      await h.expectToast(shown(h, refusal));
      expect(find.text('Layali Bistro'), findsOneWidget);
    });
  });

  group('export', () {
    testWidgets('ADM-ORG-022 the workbook: one sheet, seven columns, every '
        'organization, the engine\'s toasts', (tester) async {
      final h = await pumpOrgs(tester);
      // Search narrows the table, never the file.
      await h.enterText(find.byType(DashSearchInput), 'qahwa');
      await h.exportVia();
      await h.expectToast('Exported 4 rows');
      final spec = h.exports.built.single;
      expect(spec.logoUrl, isNull, reason: "no shop picked: Madar's logo");
      final sheet = spec.sheets.single;
      expect(sheet.name, 'Organizations');
      expect(sheet.title, 'Organizations');
      expect(
        [for (final c in sheet.columns) c.header],
        [
          'Name',
          'Slug',
          'Currency',
          'Tax rate (%)',
          'Plan',
          'Created',
          'Status',
        ],
      );
      expect([for (final c in sheet.columns) c.width], [
        28,
        20,
        12,
        12,
        10,
        12,
        12,
      ]);
      expect(sheet.rows.first, [
        'Layali Bistro',
        'layali-bistro',
        'EGP',
        14,
        'Active',
      ]);
      expect(sheet.rows[2], [
        'Qahwa Corner',
        'qahwa-corner',
        'EGP',
        14,
        'Inactive',
      ]);
      expect(
        h.files.saved.single.filename,
        'Madar-Organizations-2026-10-08.xlsx',
      );
    });

    testWidgets('ADM-ORG-022 the header logo is the shop\'s own on the '
        'branding tier', (tester) async {
      final s = orgsServer();
      s.db['orgs'].update(SeedIds.sabahOrg, {
        'logo_url': 'https://cdn.madar.test/sabah/logo.png',
      });
      final h = await pumpOrgs(tester, server: s.server, db: s.db);
      await h.container
          .read(selectedOrgProvider.notifier)
          .select(SeedIds.sabahOrg);
      await h.settle();
      await h.exportVia();
      await h.flushTimers();
      expect(
        h.exports.built.single.logoUrl,
        'https://cdn.madar.test/sabah/logo.png',
      );
    });

    testWidgets('ADM-ORG-022 a failed export says "Export failed"', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      h.exports.failNext = Exception('disk full');
      await h.exportVia();
      await h.expectToast('Export failed');
      expect(h.files.saved, isEmpty);
    });

    testWidgets('ADM-ORG-022 Arabic: the file in Arabic, "Exported" in '
        'Arabic plurals', (tester) async {
      final h = await pumpOrgs(tester, locale: 'ar');
      await h.exportVia();
      await h.expectToast(h.t('excel.done', count: 4));
      final sheet = h.exports.built.single.sheets.single;
      expect(sheet.name, h.t('orgs.title'));
      expect(sheet.rows.first.last, h.t('common.active'));
    });
  });

  group('the editor in the address', () {
    testWidgets('ADM-ORG-023 New opens the provision wizard (?edit=new)', (
      tester,
    ) async {
      final h = await pumpOrgs(tester);
      await h.tapKey(const ValueKey('orgs-new'));
      expect(h.location.queryParameters['edit'], 'new');
      expect(find.text('New Organization'), findsOneWidget);
      expect(textHas('Step 1 of 3'), findsOneWidget);
    });

    testWidgets('ADM-ORG-024 ?edit=<id> opens the editor once the list has '
        'it; closing drops ?edit', (tester) async {
      final h = await pumpOrgs(
        tester,
        path: '/orgs?edit=${AdminSeed.layaliOrg}',
      );
      expect(find.text('Edit Organization'), findsOneWidget);
      await h.tapText('Cancel');
      expect(find.text('Edit Organization'), findsNothing);
      expect(h.location.queryParameters.containsKey('edit'), isFalse);
      expect(h.location.path, '/orgs');
    });

    testWidgets('ADM-ORG-024 an unknown id opens nothing', (tester) async {
      final h = await pumpOrgs(tester, path: '/orgs?edit=nope');
      expect(find.text('Edit Organization'), findsNothing);
      expect(find.text('New Organization'), findsNothing);
      expect(find.text('Layali Bistro'), findsOneWidget);
      expect(h.location.queryParameters['edit'], 'nope');
    });

    testWidgets('ADM-ORG-024 ?edit=new opens the wizard; closing drops it', (
      tester,
    ) async {
      final h = await pumpOrgs(tester, path: '/orgs?edit=new');
      expect(find.text('New Organization'), findsOneWidget);
      await h.tapText('Cancel');
      expect(find.text('New Organization'), findsNothing);
      expect(h.location.queryParameters.containsKey('edit'), isFalse);
    });

    testWidgets('ADM-ORG-024 leaving the address closes the editor', (
      tester,
    ) async {
      final h = await pumpOrgs(
        tester,
        path: '/orgs?edit=${AdminSeed.qahwaOrg}',
      );
      expect(find.text('Edit Organization'), findsOneWidget);
      await h.go('/orgs');
      expect(find.text('Edit Organization'), findsNothing);
      expect(find.text('Qahwa Corner'), findsOneWidget);
    });
  });
}
