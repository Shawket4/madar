// Choices & add-ons: each choice with its add-ons under it, the search by
// add-on, the switch that saves at once, "New add-on", the order, and the page
// for somebody who may only look (the web's `choices-page.test.tsx`).
import 'dart:async';

import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/choices/choice_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/choices/choices_page.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'support.dart' show previewSettles;

const String _path = '/menu/groups';
const String _one = '/choices/{id}';

String _group(String key) => MenuSeedIds.group(key);
String _option(String group, String key) => MenuSeedIds.option(group, key);

Finder _choice(String key) => find.byKey(ValueKey('choice-${_group(key)}'));
Finder _in(Finder scope, Finder f) => find.descendant(of: scope, matching: f);
Finder _addon(String id) => find.byKey(ValueKey('addon-$id'));

Future<void> _search(DashHarness h, String text) =>
    h.enterText(find.byType(DashSearchInput), text);

Map<String, Object?> _optionOf(MockDb db, String group, String option) =>
    (db[MenuTables.groups].find(_group(group))!['options'] as List)
        .cast<Map<String, Object?>>()
        .firstWhere((o) => o['id'] == _option(group, option));

void main() {
  testWidgets('every choice, in order, with its add-ons, prices and switches', (
    tester,
  ) async {
    final h = await pumpMenu(tester, path: _path);
    final milk = _choice('milk');
    expect(_in(milk, find.text('Milk')), findsOneWidget);
    expect(_in(milk, find.text('6 add-ons')), findsOneWidget);
    expect(_in(milk, find.text('Oat milk')), findsOneWidget);
    expect(_in(milk, find.textContaining('EGP 25.00')), findsOneWidget);
    expect(_in(milk, find.text(h.t('menu.groups.free'))), findsNWidgets(2));
    expect(switchOf('Oat milk: on sale'), findsOneWidget);
    expect(
      tester.getTopLeft(milk).dy,
      lessThan(tester.getTopLeft(_choice('extras')).dy),
    );
    expect(find.text(h.t('menu.groups.newAddon')), findsOneWidget);
  });

  testWidgets('the search finds an add-on and shows it under its choice', (
    tester,
  ) async {
    final h = await pumpMenu(tester, path: _path);
    await _search(h, 'oat');
    expect(find.byType(AddonList), findsOneWidget);
    expect(_in(_choice('milk'), find.text('Oat milk')), findsOneWidget);
    expect(find.text('Skimmed'), findsNothing);
    // Some of them can't be put in order among all.
    expect(find.bySemanticsLabel(RegExp('^Drag ')), findsNothing);
    // By its Arabic name too; a choice's own name keeps all its add-ons.
    await _search(h, 'شوفان');
    expect(find.text('Oat milk'), findsOneWidget);
    await _search(h, 'milk');
    expect(find.text('Skimmed'), findsOneWidget);
    await _search(h, 'zzz');
    expect(find.text(h.t('menu.groups.noMatch')), findsOneWidget);
  });

  testWidgets('a switch saves the whole choice at once; the list follows', (
    tester,
  ) async {
    final s = menuServer();
    final h = await pumpMenu(tester, path: _path, seeded: s);
    await h.tap(switchOf('Oat milk: on sale'));
    await h.settle();
    final put = h.server.callsTo(_one, method: 'PUT').single;
    final body = (put.body! as Map).cast<String, Object?>();
    expect(body['revision'], isNotNull);
    expect((body['options']! as List), hasLength(6));
    expect(_optionOf(s.db, 'milk', 'oat')['is_active'], isFalse);
    expect(
      tester.widget<DashSwitch>(switchOf('Oat milk: on sale')).value,
      isFalse,
    );
    expect(find.text('6 add-ons · 1 off'), findsOneWidget);
    await h.expectToast(h.t('common.savedChanges'));
  });

  testWidgets('a choice somebody else saved meanwhile is read again, once', (
    tester,
  ) async {
    final s = menuServer();
    s.server.fail(
      'PUT',
      _one,
      MockResponse.conflict('Someone else saved it', code: 'CHOICE_CHANGED'),
    );
    final h = await pumpMenu(tester, path: _path, seeded: s);
    await h.tap(switchOf('Oat milk: on sale'));
    await h.settle();
    expect(h.server.callsTo(_one, method: 'PUT'), hasLength(2));
    expect(_optionOf(s.db, 'milk', 'oat')['is_active'], isFalse);
    await h.flushTimers();
  });

  testWidgets('a refused switch goes back and says why', (tester) async {
    final s = menuServer();
    final no = MockResponse.badRequest('Not today');
    s.server.fail('PUT', _one, no);
    final h = await pumpMenu(tester, path: _path, seeded: s);
    await h.tap(switchOf('Oat milk: on sale'));
    await h.settle();
    expect(
      tester.widget<DashSwitch>(switchOf('Oat milk: on sale')).value,
      isTrue,
    );
    await h.expectToast(h.refusalWords(no));
  });

  testWidgets('"New add-on" asks which choice, then opens it on a new line', (
    tester,
  ) async {
    final h = await pumpMenu(tester, path: _path);
    await h.tap(button(h.t('menu.groups.newAddon')));
    expect(find.text(h.t('menu.groups.newAddonWhere')), findsOneWidget);
    await h.tapKey(ValueKey('new-addon-in-${_group('extras')}'));
    expect(find.byType(ChoiceEditorDialog), findsOneWidget);
    expect(h.location.queryParameters['edit'], _group('extras'));
    // Five add-ons and the empty one.
    expect(find.byKey(const ValueKey('choice-option-name-5')), findsOneWidget);
    await previewSettles(h);
    // Leaving it untouched asks nothing.
    await h.tapText(h.t('choices.actions.cancel'));
    expect(find.byType(ChoiceEditorDialog), findsNothing);
    expect(h.location.queryParameters.containsKey('edit'), isFalse);
  });

  testWidgets('moving one writes the order; deleting one asks by name', (
    tester,
  ) async {
    final s = menuServer();
    final h = await pumpMenu(tester, path: _path, seeded: s);
    await h.tap(
      _in(
        _choice('milk'),
        find.bySemanticsLabel(h.t('menu.studio.steps.moveDown')),
      ),
    );
    await h.settle();
    expect(
      tester.getTopLeft(_choice('extras')).dy,
      lessThan(tester.getTopLeft(_choice('milk')).dy),
    );
    await h.expectToast(h.t('common.savedChanges'));
    await rowAct(h, 'Extras', h.t('common.delete'));
    expect(
      find.text(h.t('menu.groups.deleteTitle', args: {'name': 'Extras'})),
      findsOneWidget,
    );
  });

  testWidgets('without menu.items.edit: to look, nothing to change', (
    tester,
  ) async {
    final h = await pumpMenu(
      tester,
      path: _path,
      seeded: menuServer(
        persona: Persona.limited,
        caps: const ['menu.items.read'],
      ),
    );
    expect(button(h.t('menu.groups.newAddon')), findsNothing);
    expect(
      tester.widget<DashSwitch>(switchOf('Oat milk: on sale')).enabled,
      isFalse,
    );
    expect(_in(_choice('milk'), find.byType(DashMenu)), findsNothing);
    await h.tap(_in(_choice('milk'), find.text('Milk')));
    expect(find.byType(ChoiceEditorDialog), findsOneWidget);
    expect(find.text(h.t('choices.actions.save')), findsNothing);
    await previewSettles(h);
  });

  testWidgets('a long list shows the first nine, then all of them', (
    tester,
  ) async {
    final s = menuServer();
    final milk = s.db[MenuTables.groups].find(_group('milk'))!;
    final options = (milk['options'] as List).cast<Map<String, Object?>>();
    milk['options'] = [
      ...options,
      for (var i = 0; i < 8; i++)
        {
          ...options.first,
          'id': mockUuid('extra-milk-$i'),
          'name': 'Milk no. $i',
          'name_translations': {'en': 'Milk no. $i'},
          'sort': 10 + i,
        },
    ];
    final h = await pumpMenu(tester, path: _path, seeded: s);
    expect(_in(_choice('milk'), find.byType(DashSwitch)), findsNWidgets(9));
    await h.tapText(h.t('menu.groups.showAll', count: 14));
    expect(_addon(mockUuid('extra-milk-7')), findsOneWidget);
    await h.tapText(h.t('menu.groups.showFewer'));
    expect(_addon(mockUuid('extra-milk-7')), findsNothing);
  });
}
