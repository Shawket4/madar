// Settings › Stock and suppliers (`/settings/stock`, web
// `stock/stock-settings.test.tsx`), driven through the real app shell.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart' show Restricted;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_setup/src/stock_rules/term_dialog.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'support.dart';

Finder _key(String k) => find.byKey(ValueKey(k));
Finder _input(String k) => inside(_key(k), find.byType(EditableText));

void main() {
  testWidgets("company-wide stock rules are the owner's only, even with the "
      'settings right', (tester) async {
    final b = stockBackend();
    grantOnly(b.server, const ['inventory.adjust', 'org.settings.edit']);
    await pumpStockRules(tester, b);
    expect(_key('stock-rules-ro'), findsOneWidget);
    expect(
      tester.widget<DashNumberField>(_key('count-tolerance')).enabled,
      isFalse,
    );
    expect(
      tester
          .widgetList<DashSwitchField>(find.byType(DashSwitchField))
          .every((s) => !s.enabled),
      isTrue,
    );
  });

  testWidgets('the owner saves only what changed', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b);
    expect(saveButton, findsNothing);
    await h.tap(inside(_key('transfer-partial'), find.byType(DashSwitch)));
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(b.server.callsTo(stockPath, method: 'PUT').single.body, {
      'stocktake_variance_threshold_pct': 5.0,
      'transfer_partial_receive': true,
    });
    expect(saveButton, findsNothing);
  });

  testWidgets('a sending place with its own markup is listed; taking it off '
      "goes back to the business's", (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b);
    final differ = _key('differ-markup');
    expect(inside(differ, find.text('Zamalek')), findsOneWidget);
    expect(inside(differ, find.text('Maadi')), findsNothing);
    await h.tap(inside(differ, find.byType(DashIconButton)));
    await h.tap(saveButton);
    await h.expectToast('Saved');
    final body =
        b.server.callsTo(stockPath, method: 'PUT').single.body!
            as Map<String, Object?>;
    expect(body['transfer_location_markups'], [
      {'branch_id': SeedIds.zamalek, 'markup_bp': null},
      {'branch_id': SeedIds.maadi, 'markup_bp': null},
    ]);
  });

  testWidgets('an empty order limit is no limit, and the tolerance travels as '
      'basis points', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b, tab: 'purchasing');
    await h.enterText(_input('po-limit'), '');
    await h.enterText(_input('bill-tolerance'), '3.25');
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(b.server.callsTo(purchasingPath, method: 'PUT').single.body, {
      'po_approve_over': null,
      'bill_control': 'received',
      'bill_price_tolerance_bp': 325,
      'bill_match_blocks': false,
    });
  });

  testWidgets('an order limit that is no amount is refused, never saved as '
      'no limit', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b, tab: 'purchasing');
    await h.enterText(_input('po-limit'), '2000 EGP');
    await h.tap(saveButton);
    await h.expectToast(h.t('inputs.unreadable'));
    expect(b.server.callsTo(purchasingPath, method: 'PUT'), isEmpty);
    await h.enterText(_input('po-limit'), '2000');
    await h.tap(saveButton);
    await h.expectToast('Saved');
    expect(
      (b.server.callsTo(purchasingPath, method: 'PUT').single.body!
          as Map)['po_approve_over'],
      200000,
    );
  });

  testWidgets('a rule whose number box is empty is refused, never saved as '
      'the number before', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b, tab: 'purchasing');
    await h.enterText(_input('bill-tolerance'), '');
    await h.tap(saveButton);
    await h.expectToast(h.t('inputs.unreadable'));
    expect(b.server.callsTo(purchasingPath, method: 'PUT'), isEmpty);

    final counts = stockBackend();
    final c = await pumpStockRules(tester, counts);
    for (final box in ['count-tolerance', 'transfer-overdue']) {
      await c.enterText(_input(box), '');
      await c.tap(saveButton);
      await c.expectToast(c.t('inputs.unreadable'));
      expect(counts.server.callsTo(stockPath, method: 'PUT'), isEmpty);
      await c.enterText(_input(box), '7');
    }
    // A markup box that is taken away by "at cost" no longer stands in the way.
    await c.enterText(_input('transfer-markup'), '');
    await c.tap(find.text(c.t('inventory.settings.transfers.pricingCost')));
    await c.tap(saveButton);
    await c.expectToast('Saved');
    expect(counts.server.callsTo(stockPath, method: 'PUT').single.body, {
      'stocktake_variance_threshold_pct': 7.0,
      'transfer_overdue_hours': 7,
      'transfer_pricing': 'cost',
    });
  });

  testWidgets('unsaved rules ask before another tab', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b);
    await h.tap(inside(_key('transfer-partial'), find.byType(DashSwitch)));
    await h.tap(find.text(h.t('nav.settingsPurchasing')));
    expect(find.byType(DashConfirmDialog), findsOneWidget);
    expect(_key('po-limit'), findsNothing);
  });

  testWidgets('payment terms: a row opens its form, the last line takes the '
      'rest, and the note is kept', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b, tab: 'terms');
    expect(find.text('50%: 0 days after the bill date'), findsOneWidget);
    expect(find.text('The rest: Day 10 of next month'), findsOneWidget);
    await h.tap(find.text('Half now'));
    expect(find.byType(TermDialog), findsOneWidget);
    await h.enterText(_input('term-line-0-percent'), '30');
    await h.tap(inside(find.byType(TermDialog), saveButton));
    await h.expectToast('Saved.');
    final call = b.server.calls.lastWhere(
      (c) => c.path == '/purchasing/payment-terms/term-1' && c.method != 'GET',
    );
    final body = call.body! as Map<String, Object?>;
    expect(body['note'], 'kept');
    expect(
      [for (final l in body['lines']! as List) (l as Map)['percent_bp']],
      [3000, 7000],
    );
  });

  testWidgets('a term with an empty days box waits; with one typed it saves '
      'that', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b, tab: 'terms');
    await h.tap(find.text('Half now'));
    final save = inside(find.byType(TermDialog), saveButton);
    Iterable<MockCall> sent() =>
        b.server.calls.where((c) => c.method == 'PATCH');
    for (final typed in ['', '45 days']) {
      await h.enterText(_input('term-line-0-days'), typed);
      await h.tap(save);
      expect(sent(), isEmpty);
    }
    await h.enterText(_input('term-line-0-days'), '45');
    await h.tap(save);
    await h.expectToast('Saved.');
    expect(((sent().single.body! as Map)['lines']! as List).first['days'], 45);
  });

  testWidgets('deleting a term asks first, by its name', (tester) async {
    final b = stockBackend();
    final h = await pumpStockRules(tester, b, tab: 'terms');
    await h.tap(find.byType(DashRowMenu));
    await h.tap(find.text('Delete'));
    expect(find.text('Delete "Half now"?'), findsOneWidget);
    await h.tap(
      inside(find.byType(DashConfirmDialog), find.text('Delete')).last,
    );
    expect(find.text(h.t('payables.terms.empty')), findsOneWidget);
  });

  testWidgets('only the tabs somebody may open', (tester) async {
    final b = stockBackend();
    grantOnly(b.server, const ['purchasing.bills.post']);
    final h = await pumpStockRules(tester, b);
    expect(_key('terms-table'), findsOneWidget);
    expect(find.text(h.t('nav.settingsCounts')), findsNothing);
    expect(b.server.callsTo(stockPath), isEmpty);
  });

  testWidgets('no right to any of them is told so', (tester) async {
    final b = stockBackend();
    grantOnly(b.server, const ['orders.read']);
    await pumpStockRules(tester, b);
    expect(find.byType(Restricted), findsOneWidget);
  });

  testWidgets('a failed read says so, with Retry', (tester) async {
    final b = stockBackend();
    b.server.fail('GET', stockPath, MockResponse.error(500, 'boom'));
    await pumpStockRules(tester, b);
    expect(_key('rules-failed'), findsOneWidget);
  });

  for (final (lang, size, tab) in [
    ('en', DashSize.desktop, 'counts'),
    ('ar', DashSize.phone, 'counts'),
    ('en', DashSize.desktop, 'purchasing'),
    ('en', DashSize.desktop, 'terms'),
    ('ar', DashSize.phone, 'terms'),
  ]) {
    testWidgets('picture: $tab, ${size.name} $lang', (tester) async {
      final b = stockBackend();
      final h = await pumpStockRules(
        tester,
        b,
        tab: tab,
        size: size,
        locale: lang,
      );
      await h.shot(tab);
      if (tab == 'terms') {
        await h.tap(_key('term-new'));
        await h.shot('term-dialog');
      }
    });
  }
}
