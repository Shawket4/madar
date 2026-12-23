// The command palette: Ctrl/Cmd+K, the pages this person sees, ranked
// matching, the keyboard, the phone's search action.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show DashPressable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Future<void> ctrlK(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
}

void main() {
  test('matchPlace: every word typed, in the name first, then in what the '
      'row also answers to', () {
    expect(matchPlace('Tills', '/tills', ''), 1);
    expect(matchPlace('Tills', '/tills', 'till'), 1);
    expect(matchPlace('Till rules', '', 'rules'), 0.8);
    expect(matchPlace('Branches', 'devices tablets', 'tablets'), 0.4);
    expect(matchPlace('Add a person', 'People', 'person add'), greaterThan(0));
    // Letters scattered over the name are no match.
    expect(matchPlace('Sales by table', '/reports/sales', 'tablets'), 0);
  });

  List<String> options(WidgetTester tester) => [
    for (final w in tester.widgetList<PrefetchOnIntent>(
      find.descendant(
        of: find.byType(DashCommandPalette),
        matching: find.byType(PrefetchOnIntent),
      ),
    ))
      w.to,
  ];

  Future<void> search(DashHarness h, String words) async {
    if (find.byType(DashCommandPalette).evaluate().isEmpty) {
      await ctrlK(h.tester);
      await h.settle();
    }
    await h.enterText(find.byType(DashCommandPalette), words);
  }

  Finder inPalette(String words) => find.descendant(
    of: find.byType(DashCommandPalette),
    matching: text(words),
  );

  testWidgets('finds a page the sidebar folds, a tab by its own name, and a '
      'settings pane', (tester) async {
    final h = await pumpShell(tester);
    await search(h, 'transfers');
    await h.tap(inPalette('Transfers'));
    expect(h.location.path, '/inventory/transfers');
    await search(h, 'deals');
    // The page it is a tab of, beside it.
    expect(inPalette('Offers'), findsWidgets);
    await h.shot('palette/tab');
    await h.tap(inPalette('Deals'));
    expect(h.location.toString(), '/offers?tab=deals');
    await search(h, 'till rules');
    await h.tap(inPalette('Till rules'));
    expect(h.location.path, '/settings/till-rules');
  });

  testWidgets('finds what moved, by its old words', (tester) async {
    final h = await pumpShell(tester);
    await search(h, 'tablets');
    expect(options(tester), ['/branches']);
    await search(h, 'addons');
    expect(options(tester), ['/menu/groups']);
    // A name comes before a page that only answers to the word.
    await search(h, 'stock');
    expect(options(tester).first, '/inventory/counts');
  });

  testWidgets('adds a person from anywhere, for whoever may', (tester) async {
    final h = await pumpShell(tester);
    await search(h, 'add a person');
    await h.tap(inPalette('Add a person'));
    expect(h.location.path, '/people/new');
    final limited = await pumpShell(tester, persona: Persona.limited);
    await search(limited, 'add a person');
    expect(options(tester), isEmpty);
  });

  testWidgets('ADM-APP-070 ADM-APP-071 ADM-APP-072: Ctrl+K opens it, typing '
      'narrows, a pick navigates', (tester) async {
    final h = await pumpShell(tester);
    await ctrlK(tester);
    await h.settle();
    // The title and the hint are for screen readers only, as on the web.
    expect(text('Jump to any page'), findsNothing);
    expect(
      tester.getSemantics(find.byType(DashCommandPalette)),
      isSemantics(label: 'Search', hint: 'Jump to any page'),
    );
    expect(
      find.descendant(
        of: find.byType(DashCommandPalette),
        matching: text('Orders'),
      ),
      findsWidgets,
    );
    await h.shot('palette/open');
    await h.enterText(find.byType(DashCommandPalette), 'tills');
    expect(inPalette('Tills'), findsWidgets);
    expect(
      find.descendant(
        of: find.byType(DashCommandPalette),
        matching: text('Orders'),
      ),
      findsNothing,
    );
    await h.shot('palette/filtered');
    await h.tap(inPalette('Tills').first);
    expect(h.location.path, '/tills');
    expect(find.byType(DashCommandPalette), findsNothing);
  });

  testWidgets('ADM-APP-070: Ctrl+K again closes it', (tester) async {
    final h = await pumpShell(tester);
    await ctrlK(tester);
    await h.settle();
    expect(find.byType(DashCommandPalette), findsOneWidget);
    await ctrlK(tester);
    await h.settle();
    expect(find.byType(DashCommandPalette), findsNothing);
  });

  testWidgets('ADM-APP-071: arrows move, Enter opens', (tester) async {
    final h = await pumpShell(tester);
    await h.tap(labelled('Search').first);
    await h.enterText(find.byType(DashCommandPalette), 'reports');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await h.settle(rounds: 2);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await h.settle();
    expect(find.byType(DashCommandPalette), findsNothing);
    expect(h.location.path, startsWith('/'));
    expect(h.location.path, isNot('/'));
  });

  testWidgets('ADM-APP-072: no match says so', (tester) async {
    final h = await pumpShell(tester);
    await h.tap(labelled('Search').first);
    await h.enterText(find.byType(DashCommandPalette), 'zzzzqq');
    expect(text('No results found'), findsOneWidget);
  });

  testWidgets('ADM-APP-031 ADM-APP-072: only the pages this person sees', (
    tester,
  ) async {
    final h = await pumpShell(tester, persona: Persona.limited);
    await h.tap(labelled('Search').first);
    final p = find.byType(DashCommandPalette);
    expect(find.descendant(of: p, matching: text('Tills')), findsOneWidget);
    // Offers opens on the tabs their rights open.
    expect(find.descendant(of: p, matching: text('Deals')), findsOneWidget);
    expect(find.descendant(of: p, matching: text('Floor')), findsNothing);
    expect(find.descendant(of: p, matching: text('Discounts')), findsNothing);
  });

  testWidgets('ADM-APP-070: the Search button, then Ctrl+K: one palette, and '
      'Ctrl+K closes it', (tester) async {
    final h = await pumpShell(tester);
    await h.tap(labelled('Search').first);
    expect(find.byType(DashCommandPalette), findsOneWidget);
    await ctrlK(tester);
    await h.settle();
    expect(find.byType(DashCommandPalette), findsNothing);
    await ctrlK(tester);
    await h.settle();
    expect(find.byType(DashCommandPalette), findsOneWidget);
    // The button while it is open opens no second one.
    await showDashCommandPalette(tester.element(find.byType(PaletteButton)));
    await h.settle();
    expect(find.byType(DashCommandPalette), findsOneWidget);
  });

  testWidgets('ADM-APP-071: the highlight never leaves the list\'s view', (
    tester,
  ) async {
    final h = await pumpShell(tester);
    await ctrlK(tester);
    await h.settle();
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await h.settle(rounds: 1);
    }
    final palette = find.byType(DashCommandPalette);
    final list = find.descendant(
      of: palette,
      matching: find.byType(SingleChildScrollView),
    );
    final row = find.descendant(
      of: palette,
      matching: find.byWidgetPredicate(
        (w) => w is DashPressable && w.selected == true,
      ),
    );
    final view = tester.getRect(list);
    final r = tester.getRect(row);
    expect(r.top, greaterThanOrEqualTo(view.top - 0.5));
    expect(r.bottom, lessThanOrEqualTo(view.bottom + 0.5));
  });

  testWidgets('ADM-APP-073: a pick keeps the branch and the period', (
    tester,
  ) async {
    final h = await pumpShell(
      tester,
      path: '/?branchId=${SeedIds.zamalek}&preset=7d',
    );
    await ctrlK(tester);
    await h.settle();
    await h.enterText(find.byType(DashCommandPalette), 'tills');
    await h.tap(inPalette('Tills').first);
    expect(h.location.path, '/tills');
    expect(h.container.read(scopeProvider).branchId, SeedIds.zamalek);
    expect(h.container.read(scopeProvider).preset, ScopePreset.last7Days);
  });
}
