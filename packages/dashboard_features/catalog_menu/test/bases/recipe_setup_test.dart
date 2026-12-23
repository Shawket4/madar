// Recipe setup: Bases and Packaging as two tabs of one page; a base edited and
// deleted; a rule that says how many sizes change, then changes them (the web's
// `packaging-and-grid.test.tsx`).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/bases/base_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/bases/rule_dialog.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'support.dart' show sizesUsing;

const String _bases = '/menu/recipe-setup?tab=bases';
const String _packaging = '/menu/recipe-setup?tab=packaging';
const String _ruleT = '/packaging-rules/{id}';
const String _applyT = '/packaging-rules/apply';

/// The writes that were not a question first.
List<MockCall> _real(DashHarness h, String template, String method) => [
  for (final c in h.server.callsTo(template, method: method))
    if (!c.query.containsKey('dry_run')) c,
];

Finder _inConfirm(String text) => find.descendant(
  of: find.byType(DashConfirmDialog),
  matching: find.text(text),
);

void main() {
  testWidgets('two tabs of one page; each has its own list and button', (
    tester,
  ) async {
    final h = await pumpMenu(tester, path: '/menu/recipe-setup');
    expect(find.text(h.t('modeling.setup.title')), findsWidgets);
    expect(button(h.t('modeling.bases.new')), findsOneWidget);
    expect(find.text('Espresso shot'), findsOneWidget);
    await h.tapText(h.t('modeling.setup.packaging'));
    expect(h.location.queryParameters['tab'], 'packaging');
    expect(button(h.t('modeling.packaging.new')), findsOneWidget);
    expect(find.text('Hot cup'), findsOneWidget);
    // There is no second button to remember.
    expect(find.text(h.t('modeling.packaging.apply')), findsNothing);
  });

  testWidgets('a base opens from its row and saves its name', (tester) async {
    final s = menuServer();
    final h = await pumpMenu(tester, path: _bases, seeded: s);
    await h.tapText('Espresso shot');
    expect(find.byType(BaseEditorDialog), findsOneWidget);
    await h.enterText(
      find
          .descendant(
            of: find.byType(BaseEditorDialog),
            matching: find.byType(DashTextField),
          )
          .first,
      'Espresso, double',
    );
    await h.tapText(h.t('common.save'));
    await h.settle();
    expect(
      s.db[MenuTables.bases].find(MenuSeedIds.base('espresso'))!['name'],
      'Espresso, double',
    );
    expect(find.byType(BaseEditorDialog), findsNothing);
    await h.flushTimers();
  });

  testWidgets('deleting a base says how many sizes lose its lines', (
    tester,
  ) async {
    final s = menuServer();
    final h = await pumpMenu(tester, path: _bases, seeded: s);
    final count = sizesUsing(s.db, MenuSeedIds.base('espresso'));
    await rowAct(h, 'Espresso shot', h.t('common.delete'));
    expect(
      _inConfirm(h.t('modeling.bases.deleteReach', count: count)),
      findsOneWidget,
    );
    await h.tap(_inConfirm(h.t('common.delete')));
    await h.settle();
    expect(find.text('Espresso shot'), findsNothing);
    await h.flushTimers();
  });

  testWidgets('deleting a rule asks with the reach, then applies', (
    tester,
  ) async {
    final h = await pumpMenu(tester, path: _packaging);
    await rowAct(h, 'Hot cup', h.t('common.delete'));
    await h.settle();
    // The question asked the server; nothing is written yet.
    expect(h.server.callsTo(_ruleT, method: 'DELETE'), hasLength(1));
    expect(_real(h, _ruleT, 'DELETE'), isEmpty);
    expect(find.text('Hot cup'), findsOneWidget);
    expect(find.textContaining('typed by hand keeps its own'), findsOneWidget);
    await h.tap(_inConfirm(h.t('common.delete')));
    await h.settle();
    expect(_real(h, _ruleT, 'DELETE'), hasLength(1));
    expect(_real(h, _applyT, 'POST'), hasLength(1));
    expect(find.text('Hot cup'), findsNothing);
    await h.flushTimers();
  });

  testWidgets('a rule for an item asks nothing about its category', (
    tester,
  ) async {
    final h = await pumpMenu(tester, path: _packaging);
    await h.tapText('Espresso to go (paused)');
    expect(find.byType(RuleDialog), findsOneWidget);
    expect(find.text(h.t('modeling.packaging.matchCategory')), findsNothing);
    expect(find.text(h.t('modeling.packaging.matchSize')), findsOneWidget);
  });

  testWidgets('saved, but not applied: it says so and offers Retry', (
    tester,
  ) async {
    final s = menuServer();
    final h = await pumpMenu(tester, path: _packaging, seeded: s);
    await rowAct(h, 'Hot cup', h.t('common.delete'));
    await h.settle();
    s.server.fail('POST', _applyT, MockResponse.error(500, 'boom'));
    await h.tap(_inConfirm(h.t('common.delete')));
    await h.settle();
    await h.tapText(h.t('common.retry'));
    await h.settle();
    expect(_real(h, _applyT, 'POST'), hasLength(2));
    await h.flushTimers();
  });

  testWidgets('without the right to reach the menu, it says when it follows', (
    tester,
  ) async {
    final h = await pumpMenu(
      tester,
      path: _packaging,
      seeded: menuServer(
        caps: const ['menu.items.read', 'menu.items.edit', 'inventory.read'],
      ),
    );
    await rowAct(h, 'Hot cup', h.t('common.delete'));
    expect(_inConfirm(h.t('modeling.packaging.laterNote')), findsOneWidget);
    await h.tap(_inConfirm(h.t('common.delete')));
    await h.settle();
    expect(h.server.callsTo(_applyT), isEmpty);
    await h.expectToast(h.t('common.savedChanges'));
  });
}
