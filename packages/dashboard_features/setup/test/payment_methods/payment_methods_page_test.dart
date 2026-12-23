// `/settings/payment-methods`, the Payment Methods tab, the editor and the
// export, driven through the real app shell (SET-PAY-001..021, -037, -038,
// -041; SET-SHL-012/013).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/payment_methods/payment_method_dialog.dart';

import 'package:dashboard_setup/src/payment_methods/payment_methods_page.dart';
import 'package:dashboard_setup/src/payment_methods/pm_data.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'pm_support.dart';

Finder _dialog() => find.byType(PaymentMethodDialog);
Finder _inDialog(Finder f) => find.descendant(of: _dialog(), matching: f);
Finder _key(String k) => find.byKey(ValueKey(k));

/// The names the table shows, in order.
List<String> _names(WidgetTester tester) => [
  for (final e in inPage(find.byType(PmNameCell)).evaluate())
    (e.widget as PmNameCell).method.name,
];

void main() {
  group('header and tabs', () {
    testWidgets('the two tabs, in the address', (tester) async {
      final h = await pumpPm(tester);
      expect(inPage(find.byType(PmNameCell)), findsNWidgets(8));
      await h.tap(pageTab('By branch'));
      expect(h.location.queryParameters, {'tab': 'availability'});
      expect(inPage(find.byType(PmNameCell)), findsNothing);
      expect(inPage(_key('pm-add')), findsNothing);
      expect(inPage(_key('pm-pick-branch')), findsOneWidget);
    });

    testWidgets('without payment_methods.edit the page says so and reads '
        'nothing', (tester) async {
      final h = await pumpPm(tester, persona: Persona.manager);
      expect(find.byType(Restricted), findsOneWidget);
      expect(h.server.callsTo(PmRoutes.list), isEmpty);
    });

    testWidgets("a Free shop sees neither Talabat's tenders nor partner "
        'sharing', (tester) async {
      final m = setupMockServer();
      m.db['orgs'].get(SeedIds.sabahOrg)['plan'] = 'free';
      final h = await pumpPm(tester, backend: m);
      expect(_names(tester), isNot(contains('talabat_online')));
      expect(inPage(find.text('Partners')), findsNothing);
      await h.tap(inPage(find.text('InstaPay')));
      expect(_inDialog(_key('pm-visible')), findsNothing);
      await h.tap(_inDialog(find.widgetWithText(DashButton, 'Save')));
      final body =
          h.server.callsTo(PmRoutes.method, method: 'PUT').single.body!
              as Map<String, Object?>;
      expect(body.containsKey('visible_in_integrations'), isFalse);
      await h.expectToast('Saved');
    });

    testWidgets('SET-PAY-001 no org in scope: the title and "Select an '
        'organization", nothing read', (tester) async {
      final h = await pumpPm(tester, persona: Persona.platform);
      expect(inPage(find.text('Payment methods')), findsOneWidget);
      expect(inPage(find.text('Select an organization')), findsOneWidget);
      expect(inPage(find.byKey(const ValueKey('pm-add'))), findsNothing);
      expect(h.server.callsTo(PmRoutes.list), isEmpty);
    });

    testWidgets('SET-PAY-001 a Dawam-only org meets the module gate; '
        'nothing read', (tester) async {
      final h = await pumpPm(tester, persona: Persona.dawamOnly);
      expect(find.text(h.t('dawam.moduleOffTitle')), findsOneWidget);
      expect(find.byType(PaymentMethodsPage), findsNothing);
      expect(h.server.callsTo(PmRoutes.list), isEmpty);
    });

    testWidgets('SET-PAY-002 title, description, Export Excel and Add', (
      tester,
    ) async {
      final h = await pumpPm(tester);
      expect(inPage(find.text('Payment methods')), findsWidgets);
      expect(
        inPage(find.text(h.t('settings.paymentMethodsDesc'))),
        findsOneWidget,
      );
      final export = tester.widget<DashButton>(
        find.descendant(
          of: inPage(_key('pm-export')),
          matching: find.byType(DashButton),
        ),
      );
      expect(export.label, 'Export');
      expect(export.onPressed, isNotNull);
      expect(inPage(find.text('Add a method')), findsOneWidget);
    });

    testWidgets('SET-PAY-002 Export is disabled with no methods', (
      tester,
    ) async {
      final m = setupMockServer();
      m.db['payment_methods'].clear();
      await pumpPm(tester, backend: m);
      final export = tester.widget<DashButton>(
        find.descendant(
          of: inPage(_key('pm-export')),
          matching: find.byType(DashButton),
        ),
      );
      expect(export.onPressed, isNull);
      expect(inPage(find.text('No results found')), findsOneWidget);
    });
  });

  group('table', () {
    testWidgets('SET-PAY-005 Name: colour disc, label in the language, '
        '"System" under built-in methods', (tester) async {
      await pumpPm(tester);
      expect(_names(tester), [
        'cash',
        'card',
        'digital_wallet',
        'mixed',
        'talabat_online',
        'talabat_cash',
        'instapay',
        'gift_card',
      ]);
      expect(inPage(find.text('InstaPay')), findsOneWidget);
      expect(inPage(find.text('System')), findsNWidgets(6));
      // A hex colour is drawn as is; a name falls back to chart colour 3.
      Color discOf(String name) {
        final disc = find.byWidgetPredicate(
          (w) => w is PmDisc && w.method.name == name,
        );
        final box = tester.widget<Container>(
          find.descendant(of: disc, matching: find.byType(Container)).first,
        );
        return (box.decoration! as BoxDecoration).color!;
      }

      expect(discOf('instapay'), hexColor('#7C3AED'));
      final ctx = tester.element(inPage(find.byType(PmDisc)).first);
      expect(discOf('cash'), dashSeriesColor(ctx, 2));
    });

    testWidgets('SET-PAY-005 Arabic labels, and the English then the '
        'identifier when one is missing', (tester) async {
      final m = setupMockServer();
      m.db['payment_methods'].update(pmId('instapay'), {
        'label_translations': {'en': 'InstaPay', 'ar': ''},
      });
      m.db['payment_methods'].update(pmId('gift_card'), {
        'label_translations': <String, String>{},
      });
      await pumpPm(tester, backend: m, locale: 'ar');
      Finder name(String s) => inPage(
        find.descendant(of: find.byType(PmNameCell), matching: find.text(s)),
      );
      expect(name('نقدي'), findsOneWidget);
      expect(name('InstaPay'), findsOneWidget);
      expect(name('gift_card'), findsOneWidget);
      expect(inPage(find.text('نظامي')), findsNWidgets(6));
    });

    testWidgets('SET-PAY-007 Partners: "Hidden" only when not shared', (
      tester,
    ) async {
      await pumpPm(tester);
      // The seed hides Mixed and the gift card from partners.
      expect(inPage(find.text('Hidden')), findsNWidgets(2));
      expect(
        inPage(find.byKey(ValueKey('pm-hidden-${pmId('gift_card')}'))),
        findsOneWidget,
      );
      expect(
        inPage(find.byKey(ValueKey('pm-hidden-${pmId('mixed')}'))),
        findsOneWidget,
      );
      expect(inPage(find.text('—')), findsNWidgets(6));
    });

    testWidgets('SET-PAY-008 the status switch deactivates at once, no '
        'toast, refetch; it does not open the row', (tester) async {
      final h = await pumpPm(tester);
      final before = h.server.callsTo(PmRoutes.list).length;
      await h.tap(inPage(_key('pm-active-${pmId('card')}')));
      expect(
        h.server.callsTo(PmRoutes.deactivate).single.path,
        '/payment-methods/${pmId('card')}/deactivate',
      );
      expect(h.server.callsTo(PmRoutes.list).length, before + 1);
      expect(h.location.queryParameters['edit'], isNull);
      expect(_dialog(), findsNothing);
      expect(find.text('Saved'), findsNothing);
      // And back on.
      await h.tap(inPage(_key('pm-active-${pmId('card')}')));
      expect(
        h.server.callsTo(PmRoutes.activate).single.path,
        '/payment-methods/${pmId('card')}/activate',
      );
    });

    testWidgets('SET-PAY-009 ten a page with the pager, no Columns menu', (
      tester,
    ) async {
      final m = setupMockServer();
      for (var i = 1; i <= 4; i++) {
        m.db['payment_methods'].insert({
          'org_id': SeedIds.sabahOrg,
          'name': 'voucher_$i',
          'label_translations': {'en': 'Voucher $i', 'ar': 'قسيمة $i'},
          'color': '#334155',
          'icon': 'receipt',
          'is_cash': false,
          'is_active': true,
          'visible_in_integrations': true,
        });
      }
      DashHarness.pageSizeForTest = 10;
      final h = await pumpPm(tester, backend: m);
      expect(_names(tester), hasLength(10));
      expect(inPage(find.text(h.t('common.columns'))), findsNothing);
      expect(
        dashPagerPage(tester),
        h.t('common.page', args: {'current': 1, 'total': 2}),
      );
      await h.tap(inPage(find.bySemanticsLabel(h.t('common.next'))));
      expect(_names(tester), ['voucher_3', 'voucher_4']);
    });

    testWidgets('SET-PAY-010 (divergence) a failed read shows the error '
        'with Retry, not "No results"', (tester) async {
      final m = setupMockServer();
      final boom = MockResponse.error(500, 'Service unavailable: boom');
      m.server.fail('GET', PmRoutes.list, boom, times: null);
      final h = await pumpPm(tester, backend: m);
      expect(inPage(find.text("Couldn't load this")), findsOneWidget);
      expect(inPage(find.text(h.refusalWords(boom))), findsOneWidget);
      expect(inPage(find.text('No results found')), findsNothing);
      m.server.clearFailures();
      final gate = m.server.hold('GET', PmRoutes.list);
      final before = h.server.calls.length;
      await h.tap(inPage(find.text('Retry')));
      // On its way again: the error stays with Retry spinning, never
      // "No results".
      expect(inPage(find.text('No results found')), findsNothing);
      final table = tester.widget<DashDataTable<OrgPaymentMethod>>(
        inPage(find.byType(DashDataTable<OrgPaymentMethod>)),
      );
      expect(table.errorMessage, isNotNull);
      expect(table.retrying, isTrue);
      gate.release();
      await h.settle();
      expect(inPage(find.byType(PmNameCell)), findsNWidgets(8));
      expect(
        [for (final c in h.server.calls.skip(before)) c.path],
        ['/payment-methods'],
      );
    });

    testWidgets('SET-PAY-037 the rail shows Payment methods only with '
        'payment_methods.edit', (tester) async {
      for (final (persona, shown) in [
        (Persona.owner, true),
        (Persona.manager, false),
      ]) {
        final h = await pumpPm(tester, persona: persona);
        final rail = find.byWidgetPredicate(
          (w) => w is Text && w.data == h.t('nav.paymentMethods'),
        );
        expect(
          // The page's own title is not the rail's row.
          find.descendant(
            of: find.byType(SettingsShell),
            matching: find.descendant(
              of: find.byType(DashPressable),
              matching: rail,
            ),
          ),
          shown ? findsOneWidget : findsNothing,
          reason: persona.name,
        );
      }
    });
  });

  group('editor', () {
    test("a new method's key is made from its name", () {
      expect(keyFor('Visa Card', const []), 'visa_card');
      expect(keyFor('Visa Card', const ['visa_card']), 'visa_card_2');
      expect(keyFor('Cash', const []), 'cash_2');
      expect(keyFor('فيزا', const []), 'method');
      expect(keyFor('Talabat Pay', const []), 'pay_talabat_pay');
      expect(keyFor('Crédit', const []), 'credit');
      expect(keyFor('Cre\u0301dit É ½', const []), 'credit_e_1_2');
    });

    testWidgets('SET-PAY-011 a row tap opens its editor', (tester) async {
      final h = await pumpPm(tester);
      await h.tap(inPage(find.text('InstaPay')));
      expect(h.location.queryParameters['edit'], pmId('instapay'));
      expect(_dialog(), findsOneWidget);
    });

    testWidgets('SET-PAY-012 Add opens ?edit=new; closing removes the param '
        'and keeps the scope', (tester) async {
      final h = await pumpPm(tester, query: zamalek);
      await h.tap(inPage(_key('pm-add')));
      expect(h.location.queryParameters, {
        'branchId': SeedIds.zamalek,
        'edit': 'new',
      });
      expect(_inDialog(find.text('New payment method')), findsOneWidget);
      await h.tap(_inDialog(find.widgetWithText(DashButton, 'Cancel')));
      expect(_dialog(), findsNothing);
      expect(h.location.queryParameters, {'branchId': SeedIds.zamalek});
    });

    testWidgets('SET-PAY-012 deep links: ?edit=new opens on load, '
        '?edit=<id> once the list has it, an unknown id nothing', (
      tester,
    ) async {
      var h = await pumpPm(tester, query: '?edit=new');
      expect(_inDialog(find.text('New payment method')), findsOneWidget);

      final m = setupMockServer();
      final gate = m.server.hold('GET', PmRoutes.list);
      h = await pumpPm(tester, query: '?edit=${pmId('card')}', backend: m);
      expect(_dialog(), findsNothing);
      gate.release();
      await h.settle();
      expect(_inDialog(find.text('Edit payment method')), findsOneWidget);
      expect(_inDialog(_key('pm-id')), findsOneWidget);

      h = await pumpPm(tester, query: '?edit=${mockUuid('nope')}');
      expect(_dialog(), findsNothing);
      expect(inPage(find.byType(PmNameCell)), findsNWidgets(8));
    });

    testWidgets('SET-PAY-013 the dialog: titles and the page description', (
      tester,
    ) async {
      final h = await pumpPm(tester, query: '?edit=new');
      expect(_inDialog(find.text('New payment method')), findsOneWidget);
      expect(
        _inDialog(find.text(h.t('settings.paymentMethodsHint'))),
        findsOneWidget,
      );
    });

    testWidgets('SET-PAY-015 SET-PAY-041 labels: English required, Arabic '
        'optional and right-to-left, side by side even on a phone', (
      tester,
    ) async {
      final h = await pumpPm(tester, query: '?edit=new', size: DashSize.phone);
      final en = _inDialog(_key('pm-label-en'));
      final ar = _inDialog(_key('pm-label-ar'));
      expect(tester.widget<DashTextField>(en).placeholder, 'Visa Card');
      expect(tester.widget<DashTextField>(ar).placeholder, 'فيزا');
      expect(tester.widget<DashTextField>(ar).textDirection, TextDirection.rtl);
      expect(tester.getTopLeft(en).dy, tester.getTopLeft(ar).dy);
      final cash = _inDialog(_key('pm-is-cash'));
      final active = _inDialog(_key('pm-is-active'));
      expect(tester.getTopLeft(cash).dy, tester.getTopLeft(active).dy);
      expect(
        tester.getSize(_inDialog(_key('pm-visible'))).width,
        greaterThan(tester.getSize(cash).width * 1.8),
      );
      await h.tap(_inDialog(find.widgetWithText(DashButton, 'Save')));
      expect(_inDialog(find.text('This field is required')), findsOneWidget);
      expect(h.server.callsTo(PmRoutes.list, method: 'POST'), isEmpty);
    });

    testWidgets('SET-PAY-016 the icon select: 13 icons, Cash / Money by '
        'default', (tester) async {
      final h = await pumpPm(tester, query: '?edit=new');
      final select = tester.widget<DashSelectField<String>>(
        _inDialog(_key('pm-icon')),
      );
      expect(select.value, 'money');
      expect(
        [for (final o in select.options) o.label],
        [
          'Cash / Money',
          'Credit Card',
          'Digital Wallet',
          'Mixed / Split',
          'Delivery',
          'QR Code',
          'Bank Transfer',
          'Gift Card',
          'Mobile Pay',
          'Voucher',
          'Store Credit',
          'Loyalty Points',
          'Payment Link',
        ],
      );
      expect(select.options[1].icon, 'credit-card');
      await h.tap(_inDialog(find.text('Cash / Money')));
      await h.tap(top('Bank Transfer'));
      expect(
        tester
            .widget<DashSelectField<String>>(_inDialog(_key('pm-icon')))
            .value,
        'bank',
      );
    });

    testWidgets('SET-PAY-017 colours: 14 swatches named by their hex, the '
        'green one chosen by default', (tester) async {
      final h = await pumpPm(tester, query: '?edit=new');
      for (final hex in [
        '#0F172A', '#334155', '#10B981', '#059669', '#3B82F6', '#2563EB',
        '#8B5CF6', '#7C3AED', '#F59E0B', '#D97706', '#EF4444', '#DC2626',
        '#EC4899', '#DB2777', //
      ]) {
        expect(_inDialog(find.bySemanticsLabel(hex)), findsOneWidget);
      }
      DashPressable swatch(String hex) =>
          tester.widget(_inDialog(_key('pm-color-$hex')));
      expect(swatch('#10B981').selected, isTrue);
      await h.tap(_inDialog(_key('pm-color-#2563EB')));
      expect(swatch('#2563EB').selected, isTrue);
      expect(swatch('#10B981').selected, isFalse);
    });

    testWidgets('SET-PAY-018 switches: Accepts cash off, Active on, Share '
        'with partners on', (tester) async {
      final h = await pumpPm(tester, query: '?edit=new');
      bool on(String k) => tester
          .widget<DashSwitch>(
            find.descendant(
              of: _inDialog(_key(k)),
              matching: find.byType(DashSwitch),
            ),
          )
          .value;
      expect(on('pm-is-cash'), isFalse);
      expect(on('pm-is-active'), isTrue);
      expect(on('pm-visible'), isTrue);
      expect(
        _inDialog(find.text('Counts toward cash drawer.')),
        findsOneWidget,
      );
      expect(_inDialog(find.text('Available at checkout.')), findsOneWidget);
      expect(
        _inDialog(find.text(h.t('settings.pm.visibleInIntegrationsHint'))),
        findsOneWidget,
      );
      await h.tap(_inDialog(_key('pm-is-cash')));
      expect(on('pm-is-cash'), isTrue);
    });

    testWidgets('SET-PAY-019 Save creates with the whole body, toasts, '
        'refetches and closes', (tester) async {
      final h = await pumpPm(tester, query: '?edit=new');
      final lists = h.server.callsTo(PmRoutes.list, method: 'GET').length;
      await h.enterText(_inDialog(_key('pm-label-en')), 'Visa Card');
      await h.tap(_inDialog(_key('pm-color-#2563EB')));
      await h.tap(_inDialog(_key('pm-is-cash')));
      await h.tap(_inDialog(find.widgetWithText(DashButton, 'Save')));
      expect(h.server.callsTo(PmRoutes.list, method: 'POST').single.body, {
        'name': 'visa_card',
        'label_translations': {'en': 'Visa Card', 'ar': ''},
        'color': '#2563EB',
        'icon': 'money',
        'is_cash': true,
        'is_active': true,
        'visible_in_integrations': true,
      });
      await h.expectToast('Saved');
      expect(_dialog(), findsNothing);
      expect(h.location.queryParameters['edit'], isNull);
      expect(h.server.callsTo(PmRoutes.list, method: 'GET').length, lists + 1);
      expect(inPage(find.text('Visa Card')), findsOneWidget);
    });

    testWidgets('SET-PAY-019 Save on an edit sends every field with PUT', (
      tester,
    ) async {
      final h = await pumpPm(tester, query: '?edit=${pmId('instapay')}');
      await h.enterText(_inDialog(_key('pm-label-ar')), 'انستاباي');
      await h.tap(_inDialog(_key('pm-visible')));
      await h.tap(_inDialog(find.widgetWithText(DashButton, 'Save')));
      final put = h.server.callsTo(PmRoutes.method, method: 'PUT').single;
      expect(put.path, '/payment-methods/${pmId('instapay')}');
      expect(put.body, {
        'name': 'instapay',
        'label_translations': {'en': 'InstaPay', 'ar': 'انستاباي'},
        'color': '#7C3AED',
        'icon': 'smartphone',
        'is_cash': false,
        'is_active': true,
        'visible_in_integrations': false,
      });
      await h.expectToast('Saved');
      expect(
        inPage(find.byKey(ValueKey('pm-hidden-${pmId('instapay')}'))),
        findsOneWidget,
      );
    });

    testWidgets('SET-PAY-019 (divergence) a refetch while the dialog is '
        'open keeps what was typed', (tester) async {
      final h = await pumpPm(tester, query: '?edit=${pmId('instapay')}');
      await h.enterText(_inDialog(_key('pm-label-en')), 'InstaPay EG');
      final lists = h.server.callsTo(PmRoutes.list).length;
      h.container.read(realtimeBusProvider).invalidate(const [
        '/payment-methods',
      ]);
      await h.settle();
      expect(h.server.callsTo(PmRoutes.list).length, lists + 1);
      expect(
        tester.widget<DashTextField>(_inDialog(_key('pm-label-en'))).value,
        'InstaPay EG',
      );
    });

    testWidgets("SET-PAY-019 a refused Save toasts the server's words and "
        'stays open', (tester) async {
      // The page makes a key nobody holds, so only somebody else's add in
      // the same moment is refused.
      final m = setupMockServer();
      m.server.on(
        'POST',
        PmRoutes.list,
        (_) => MockResponse.conflict(PmRefusals.nameTakenInOrg),
      );
      final h = await pumpPm(tester, query: '?edit=new', backend: m);
      await h.enterText(_inDialog(_key('pm-label-en')), 'Cash again');
      await h.tap(_inDialog(find.widgetWithText(DashButton, 'Save')));
      await h.expectToast(
        h.refusalWords(MockResponse.conflict(PmRefusals.nameTakenInOrg)),
      );
      expect(_dialog(), findsOneWidget);
      expect(
        tester
            .widget<DashButton>(
              _inDialog(find.widgetWithText(DashButton, 'Save')),
            )
            .loading,
        isFalse,
      );
    });

    testWidgets('SET-PAY-019 Save spins while the answer is on its way', (
      tester,
    ) async {
      final m = setupMockServer();
      final gate = m.server.hold('POST', PmRoutes.list);
      final h = await pumpPm(tester, query: '?edit=new', backend: m);
      await h.enterText(_inDialog(_key('pm-label-en')), 'valU');
      await h.tap(_inDialog(find.widgetWithText(DashButton, 'Save')));
      expect(
        tester
            .widget<DashButton>(
              _inDialog(find.widgetWithText(DashButton, 'Save')),
            )
            .loading,
        isTrue,
      );
      gate.release();
      await h.settle();
      await h.expectToast('Saved');
      expect(_dialog(), findsNothing);
    });
  });

  group('export', () {
    testWidgets('SET-PAY-020 export: file, sheet, the four columns, the '
        'whole list', (tester) async {
      final h = await pumpPm(tester);
      await h.exportVia('Excel', inPage(_key('pm-export')));
      await h.expectToast(h.t('excel.done', count: 8));
      final spec = h.exports.built.single;
      expect(
        h.files.saved.single.filename,
        'Madar-PaymentMethods-2026-10-08.xlsx',
      );
      final sheet = spec.sheets.single;
      expect(sheet.name, 'Payment Methods');
      expect(sheet.title, 'Payment Methods');
      expect(
        [for (final c in sheet.columns) c.header],
        ['Identifier', 'Name', 'Type', 'Status'],
      );
      expect(sheet.rows.first, ['cash', 'Cash', 'Cash', 'Active']);
      expect(sheet.rows.last, [
        'gift_card',
        'Gift card',
        'Non-cash',
        'Inactive',
      ]);
      expect(sheet.rows, hasLength(8));
    });

    testWidgets('SET-PAY-020 an export failure toasts', (tester) async {
      final h = await pumpPm(tester);
      h.exports.failNext = StateError('disk full');
      await h.exportVia('Excel', inPage(_key('pm-export')));
      await h.expectToast('Export failed');
      expect(h.files.saved, isEmpty);
    });
  });

  group('phone', () {});

  group('prefetch', () {
    testWidgets('SET-PAY-038 SET-SHL-013 warming the route reads the list; '
        'opening it asks nothing more', (tester) async {
      final h = await pumpSetup(tester, path: '/settings');
      List<MockCall> lists() => h.server.callsTo(PmRoutes.list, method: 'GET');
      expect(lists(), isEmpty);
      final prefetch = h.container.read(routePrefetchesProvider)[pmPath]!;
      prefetch(
        DashPrefetcher(h.container),
        h.container.read(currentScopeProvider),
      );
      await h.settle();
      expect(lists(), hasLength(1));
      await h.go(pmPath);
      expect(inPage(find.byType(PmNameCell)), findsNWidgets(8));
      expect(lists(), hasLength(1), reason: 'served from the cache');
    });

    testWidgets('SET-PAY-038 no org in scope: nothing warmed', (tester) async {
      final h = await pumpSetup(tester, persona: Persona.platform);
      h.container.read(routePrefetchesProvider)[pmPath]!(
        DashPrefetcher(h.container),
        h.container.read(currentScopeProvider),
      );
      await h.settle();
      expect(h.server.callsTo(PmRoutes.list), isEmpty);
    });
  });
}
