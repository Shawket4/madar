// The item studio's dose block (the web's studio/dose-by-size.tsx): for each
// SAVED dose group of the item, one number field per active size (empty =
// the group's default), saved on its own with only the sizes that have a
// value, and the warning when the drink's own recipe also holds what the
// dose deducts.
//
// Seed facts: Caramel Frappé has sizes Regular / Large and the Toppings and
// Extras groups; its own recipe holds caramel syrup, which Toppings' first
// option (Caramel drizzle) also deducts. Turkish coffee has Sweetness, whose
// options deduct nothing. No seeded group is a dose: a test makes one.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/groups/group_usage_dialog.dart';
import 'package:dashboard_catalog_menu/src/studio/studio_dose.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const String dosesT = '/menu-items/{id}/doses';
const String doseT = '/menu-items/{id}/doses/{gid}';

final String toppings = MenuSeedIds.group('toppings');
final String sweetness = MenuSeedIds.group('sweetness');

/// A server where [groups] are doses (0 to 20 g, starting at 16).
({MockServer server, MockDb db}) withDoses(
  List<String> groups, {
  Map<String, Object?>? rule,
  Map<String, double>? frappeSizes,
  Persona persona = Persona.owner,
}) {
  final s = studioServer(persona: persona);
  for (final g in groups) {
    s.db[MenuTables.groups].update(g, {
      'effect': 'adds',
      'amount':
          rule ??
          {
            'min': 0,
            'max': 20,
            'step': 1,
            'default': 16,
            'decimals': 0,
            'unit': 'g',
          },
    });
  }
  if (frappeSizes != null) {
    final link = s.db[MenuTables.groupLinks]
        .where(
          (l) =>
              l['group_id'] == groups.first &&
              l['menu_item_id'] == item('frappe'),
        )
        .single;
    s.db[MenuTables.groupLinks].update(link['id']! as String, {
      'dose_by_size': frappeSizes,
    });
  }
  return s;
}

Finder block(String groupId) => find.byKey(ValueKey('studio-dose-$groupId'));

Finder sizeField(String groupId, String label) =>
    find.byKey(ValueKey('dose-size-$groupId-$label'));

DashTextField fieldOf(WidgetTester tester, String groupId, String label) =>
    tester.widget<DashTextField>(sizeField(groupId, label));

Finder saveAmounts(String groupId) => find.descendant(
  of: block(groupId),
  matching: find.widgetWithText(DashButton, 'Save amounts'),
);

Future<void> show(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('DOSE-STU-001 an item with no dose group has no block and no '
      'mark', (tester) async {
    final h = await pumpStudio(tester, key: 'frappe');
    expect(h.server.callsTo(dosesT), hasLength(1));
    expect(find.byType(StudioDoseBySize), findsNothing);
    expect(inStudio(find.byType(DoseBadge)), findsNothing);
  });

  testWidgets('DOSE-STU-002 a dose group: its mark, one field per saved '
      'size, the default as the placeholder', (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses([toppings], frappeSizes: {'Large': 18}),
    );
    await show(tester, block(toppings));
    expect(inStudio(find.byType(DoseBadge)), findsOneWidget);
    expect(inStudio(find.textContaining('Dose 0–20 g')), findsOneWidget);
    expect(
      find.descendant(
        of: block(toppings),
        matching: find.text('Starting amount per size'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: block(toppings),
        matching: find.textContaining('A size left empty starts at'),
      ),
      findsOneWidget,
    );
    final regular = fieldOf(tester, toppings, 'Regular');
    final large = fieldOf(tester, toppings, 'Large');
    expect((regular.label, regular.value), ('Regular', ''));
    expect(regular.placeholder, contains('16'));
    expect((large.label, large.value), ('Large', '18'));
    // Nothing typed yet: nothing to save.
    expect(tester.widget<DashButton>(saveAmounts(toppings)).onPressed, isNull);
    // Extras is not a dose: one block only.
    expect(find.byType(StudioDoseBySize), findsOneWidget);
    await h.shot('studio/dose-by-size');
  });

  testWidgets('DOSE-STU-003 Save amounts PUTs only the sizes that have a '
      'value, on its own', (tester) async {
    final s = withDoses([toppings], frappeSizes: {'Large': 18});
    final h = await pumpStudio(tester, key: 'frappe', seeded: s);
    await show(tester, block(toppings));
    await h.enterText(sizeField(toppings, 'Regular'), '14');
    await h.enterText(sizeField(toppings, 'Large'), '');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    final put = lastCall(h, 'PUT', doseT);
    expect(put.path, '/menu-items/${item('frappe')}/doses/$toppings');
    expect(lastBody(h, 'PUT', doseT), {
      'by_size': {'Regular': 14.0},
    });
    // The Studio's own Save was not involved.
    expect(h.server.callsTo(groupsT, method: 'PUT'), isEmpty);
    await h.expectToast('Changes saved');
    // Read again, and the fields show what the server holds.
    expect(h.server.callsTo(dosesT), hasLength(2));
    expect(fieldOf(tester, toppings, 'Regular').value, '14');
    expect(fieldOf(tester, toppings, 'Large').value, '');
    expect(tester.widget<DashButton>(saveAmounts(toppings)).onPressed, isNull);
  });

  testWidgets("DOSE-STU-004 the rule's range and precision, said before the "
      'request', (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses([toppings]),
    );
    await show(tester, block(toppings));
    await h.enterText(sizeField(toppings, 'Regular'), '21');
    await h.enterText(sizeField(toppings, 'Large'), '17.5');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    expect(
      find.descendant(
        of: block(toppings),
        matching: find.textContaining('Must be between'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: block(toppings),
        matching: find.text('Whole numbers only.'),
      ),
      findsOneWidget,
    );
    expect(h.server.callsTo(doseT, method: 'PUT'), isEmpty);
    await h.shot('studio/dose-by-size-errors');
  });

  testWidgets('DOSE-STU-005 one decimal: halves are typed and saved', (
    tester,
  ) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses(
        [toppings],
        rule: {
          'min': 0,
          'max': 20,
          'step': 0.5,
          'default': 17.5,
          'decimals': 1,
          'unit': 'g',
        },
        frappeSizes: {'Large': 18},
      ),
    );
    await show(tester, block(toppings));
    expect(fieldOf(tester, toppings, 'Large').value, '18.0');
    expect(fieldOf(tester, toppings, 'Regular').placeholder, contains('17.5'));
    await h.enterText(sizeField(toppings, 'Regular'), '14.5');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    expect(lastBody(h, 'PUT', doseT), {
      'by_size': {'Regular': 14.5, 'Large': 18.0},
    });
    await h.flushTimers();
  });

  testWidgets('DOSE-STU-006 deducted twice: the warning, and "Go to the '
      'recipe"', (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses([toppings]),
    );
    await show(tester, block(toppings));
    expect(
      find.descendant(
        of: block(toppings),
        matching: find.text(
          "This drink's own recipe also contains what this dose deducts, so "
          'it would be deducted twice. Take it out of the recipe.',
        ),
      ),
      findsOneWidget,
    );
    final go = find.descendant(
      of: block(toppings),
      matching: find.widgetWithText(DashButton, 'Go to the recipe'),
    );
    await show(tester, go);
    await h.shot('studio/dose-doubles-up');
    await h.tap(go);
    // The sizes and recipe section is in view again.
    final sizes = tester.getRect(studioText('Sizes, price & recipe').first);
    expect(sizes.top, greaterThanOrEqualTo(0));
    expect(sizes.top, lessThan(tester.view.physicalSize.height));
  });

  testWidgets('DOSE-STU-007 a dose whose options deduct nothing warns of '
      'nothing', (tester) async {
    await pumpStudio(tester, key: 'turkish', seeded: withDoses([sweetness]));
    await show(tester, block(sweetness));
    expect(
      find.descendant(
        of: block(sweetness),
        matching: find.textContaining('deducted twice'),
      ),
      findsNothing,
    );
  });

  testWidgets('DOSE-STU-008 no live option yet: nothing is deducted, said', (
    tester,
  ) async {
    final s = withDoses([sweetness]);
    final g = s.db[MenuTables.groups].find(sweetness)!;
    s.db[MenuTables.groups].update(sweetness, {
      'options': [
        for (final o in (g['options']! as List).cast<Map<String, Object?>>())
          {...o, 'is_active': false},
      ],
    });
    await pumpStudio(tester, key: 'turkish', seeded: s);
    await show(tester, block(sweetness));
    expect(
      find.descendant(
        of: block(sweetness),
        matching: find.textContaining('This dose has no option to sell yet'),
      ),
      findsOneWidget,
    );
  });

  testWidgets("DOSE-STU-009 the server refuses: its words, what was typed "
      'stays', (tester) async {
    final s = withDoses([toppings]);
    final refused = MockResponse.badRequest(
      'The amount for "Regular" must be between 0 and 20',
      code: 'DOSE_RULE_INVALID',
    );
    s.server.fail('PUT', doseT, refused);
    final h = await pumpStudio(tester, key: 'frappe', seeded: s);
    await show(tester, block(toppings));
    await h.enterText(sizeField(toppings, 'Regular'), '14');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    expect(find.text(h.refusalWords(refused)), findsWidgets);
    expect(fieldOf(tester, toppings, 'Regular').value, '14');
    expect(tester.widget<DashButton>(saveAmounts(toppings)).loading, isFalse);
    await h.flushTimers();
  });

  testWidgets('DOSE-STU-010 the doses could not be read: the studio still '
      'opens, with the mark from the group list', (tester) async {
    final s = withDoses([toppings]);
    s.server.fail('GET', dosesT, MockResponse.error(500, 'Internal error'));
    await pumpStudio(tester, key: 'frappe', seeded: s);
    expect(find.byType(StudioDoseBySize), findsNothing);
    expect(inStudio(find.byType(DoseBadge)), findsOneWidget);
  });

  testWidgets('DOSE-STU-011 phone, Arabic, dark: the block lays out', (
    tester,
  ) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses([toppings], frappeSizes: {'Large': 18}),
      size: DashSize.phone,
      locale: 'ar',
      dark: true,
    );
    await show(tester, block(toppings));
    expect(find.text('Starting amount per size'), findsNothing);
    expect(fieldOf(tester, toppings, 'Large').value, '18');
    await h.shot('studio/dose-by-size');
  });
}
