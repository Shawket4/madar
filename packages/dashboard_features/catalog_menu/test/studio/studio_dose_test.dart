// The item studio's dose block (the web's studio/dose-by-size.tsx): for each
// SAVED dose group of the item, two number fields per active size: where it
// starts (empty = the group's default) and the most it may be dialled to
// (empty = the group's max), saved together and on their own with only the
// sizes that have a value, and the warning when the drink's own recipe also
// holds what the dose deducts. Against today's production server, from
// before named stops (review S1), the block still works and the drink's
// stops are not offered. In the preview an optional dose reads "Not set".
//
// Seed facts: Caramel Frappé has sizes Regular / Large and the Toppings and
// Extras groups; its own recipe holds caramel syrup, which Toppings' first
// option (Caramel drizzle) also deducts. Turkish coffee has Sweetness, whose
// options deduct nothing. No seeded group is a dose: a test makes one.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/groups/group_usage_dialog.dart';
import 'package:dashboard_catalog_menu/src/mock/dose_mock.dart'
    show registerDoseServerBeforeStops;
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
  Map<String, double>? frappeMost,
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
  if (frappeSizes != null || frappeMost != null) {
    final link = s.db[MenuTables.groupLinks]
        .where(
          (l) =>
              l['group_id'] == groups.first &&
              l['menu_item_id'] == item('frappe'),
        )
        .single;
    s.db[MenuTables.groupLinks].update(link['id']! as String, {
      'dose_by_size': ?frappeSizes,
      'dose_max_by_size': ?frappeMost,
    });
  }
  return s;
}

Finder block(String groupId) => find.byKey(ValueKey('studio-dose-$groupId'));

Finder sizeField(String groupId, String label) =>
    find.byKey(ValueKey('dose-size-$groupId-$label'));

DashTextField fieldOf(WidgetTester tester, String groupId, String label) =>
    tester.widget<DashTextField>(sizeField(groupId, label));

/// The most a size may be dialled to ("Up to").
Finder mostField(String groupId, String label) =>
    find.byKey(ValueKey('dose-most-$groupId-$label'));

DashTextField mostOf(WidgetTester tester, String groupId, String label) =>
    tester.widget<DashTextField>(mostField(groupId, label));

Finder inBlock(String groupId, Finder f) =>
    find.descendant(of: block(groupId), matching: f);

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

  testWidgets('M0 a dose group hides Required, Min and Max', (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses([toppings]),
    );
    await show(tester, block(toppings));
    final card = find.byKey(ValueKey('studio-group-$toppings'));
    for (final k in ['required', 'min', 'max']) {
      expect(
        find.descendant(
          of: card,
          matching: find.bySemanticsLabel(h.t('menu.studio.modifiers.$k')),
        ),
        findsNothing,
      );
    }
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
        matching: find.text('Starting amount and most per size'),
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
      'max_by_size': <String, Object?>{},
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
      'max_by_size': <String, Object?>{},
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

  testWidgets('DOSE-STU-012 each size has its most: the stored ceiling, the '
      "group's max as the placeholder", (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses(
        [toppings],
        frappeSizes: {'Large': 18},
        frappeMost: {'Regular': 15},
      ),
    );
    await show(tester, block(toppings));
    expect(
      inBlock(
        toppings,
        find.text('A size with no most of its own goes up to 20 g.'),
      ),
      findsOneWidget,
    );
    final regular = mostOf(tester, toppings, 'Regular');
    final large = mostOf(tester, toppings, 'Large');
    expect((regular.label, regular.value), ('Up to', '15'));
    expect((large.label, large.value), ('Up to', ''));
    expect(large.placeholder, contains('20'));
    // The starting amounts are untouched by it.
    expect(fieldOf(tester, toppings, 'Regular').value, '');
    expect(fieldOf(tester, toppings, 'Large').value, '18');
    expect(tester.widget<DashButton>(saveAmounts(toppings)).onPressed, isNull);
    await h.shot('studio/dose-most-by-size');
  });

  testWidgets('DOSE-STU-013 one Save sends the starts and the ceilings; an '
      'empty ceiling is left out', (tester) async {
    final s = withDoses(
      [toppings],
      rule: {
        'min': 0,
        'max': 30,
        'step': 1,
        'default': 14,
        'decimals': 0,
        'unit': 'g',
      },
      frappeMost: {'Large': 25},
    );
    final h = await pumpStudio(tester, key: 'frappe', seeded: s);
    await show(tester, block(toppings));
    // A single dials up to 15 g; the double goes back to the group's 30.
    await h.enterText(mostField(toppings, 'Regular'), '15');
    await h.enterText(mostField(toppings, 'Large'), '');
    await h.enterText(sizeField(toppings, 'Large'), '18');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    expect(lastBody(h, 'PUT', doseT), {
      'by_size': {'Large': 18.0},
      'max_by_size': {'Regular': 15.0},
    });
    await h.expectToast('Changes saved');
    expect(mostOf(tester, toppings, 'Regular').value, '15');
    expect(mostOf(tester, toppings, 'Large').value, '');
    expect(fieldOf(tester, toppings, 'Large').value, '18');
    expect(tester.widget<DashButton>(saveAmounts(toppings)).onPressed, isNull);

    // Clearing the last ceiling sends an empty map: the stored one goes.
    await h.enterText(mostField(toppings, 'Regular'), '');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    expect(lastBody(h, 'PUT', doseT), {
      'by_size': {'Large': 18.0},
      'max_by_size': <String, Object?>{},
    });
    await h.flushTimers();
    expect(mostOf(tester, toppings, 'Regular').value, '');
  });

  testWidgets('DOSE-STU-014 a start above the most is refused, on the start '
      "when the size has one, else on the most (the group's default)", (
    tester,
  ) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses([toppings]),
    );
    await show(tester, block(toppings));
    // Regular starts at 18 but may only go up to 15.
    await h.enterText(sizeField(toppings, 'Regular'), '18');
    await h.enterText(mostField(toppings, 'Regular'), '15');
    // Large has no start of its own: it starts at the default, 16.
    await h.enterText(mostField(toppings, 'Large'), '12');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    const words = 'Starts above the most this size may be.';
    expect(fieldOf(tester, toppings, 'Regular').errorText, words);
    expect(mostOf(tester, toppings, 'Regular').errorText, isNull);
    expect(fieldOf(tester, toppings, 'Large').errorText, isNull);
    expect(mostOf(tester, toppings, 'Large').errorText, words);
    expect(h.server.callsTo(doseT, method: 'PUT'), isEmpty);
    await h.shot('studio/dose-most-errors');
  });

  testWidgets("DOSE-STU-015 a most outside the rule's range or precision is "
      'said before the request', (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'frappe',
      seeded: withDoses([toppings]),
    );
    await show(tester, block(toppings));
    await h.enterText(mostField(toppings, 'Regular'), '21');
    await h.enterText(mostField(toppings, 'Large'), '17.5');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    expect(
      mostOf(tester, toppings, 'Regular').errorText,
      contains('Must be between'),
    );
    expect(mostOf(tester, toppings, 'Large').errorText, 'Whole numbers only.');
    expect(h.server.callsTo(doseT, method: 'PUT'), isEmpty);
  });

  testWidgets('DOSE-STU-016 the preview dials a dose as an amount inside '
      "the size's range, never as a chip", (tester) async {
    final s = withDoses(
      [toppings],
      frappeSizes: {'Regular': 14},
      frappeMost: {'Regular': 15},
    );
    final drizzle =
        ((s.db[MenuTables.groups].find(toppings)!['options']! as List).first
                as Map)
            .cast<String, Object?>();
    final h = await pumpStudio(tester, key: 'frappe', seeded: s);
    await h.flushTimers();
    final field = inStudio(find.byKey(ValueKey('preview-dose-$toppings')));
    await show(tester, field);
    expect(field, findsOneWidget);
    final input = tester.widget<DashTextInput>(field);
    expect(input.semanticLabel, 'Toppings: amount');
    expect(input.value, '');
    expect(input.placeholder, contains('14 g'));
    expect(
      inStudio(find.text('Starts at 14 g, up to 15 g for this size.')),
      findsOneWidget,
    );
    // Its option is not a chip to tick; an ordinary group still is.
    expect(
      inStudio(
        find.byWidgetPredicate(
          (w) =>
              w is DashChoiceChip &&
              w.label.contains(drizzle['name']! as String),
        ),
      ),
      findsNothing,
    );
    expect(inStudio(find.byType(DashChoiceChip)), findsWidgets);
    // Untouched: the option is not sent at all (the size's start applies).
    var body = lastBody(h, 'POST', previewT);
    expect(body.containsKey('doses'), isFalse);
    expect(body['option_ids'], isNot(contains(drizzle['id'])));

    // Dialled past the size's ceiling: sent held to it.
    await h.enterText(field, '25');
    await h.flushTimers();
    body = lastBody(h, 'POST', previewT);
    expect(body['doses'], [
      {'amount': 15.0, 'option_id': drizzle['id']},
    ]);
    expect(body['option_ids'], isNot(contains(drizzle['id'])));
    await h.enterText(field, '12');
    await h.flushTimers();
    expect((lastBody(h, 'POST', previewT)['doses']! as List).single, {
      'amount': 12.0,
      'option_id': drizzle['id'],
    });
    // Cleared: back to the size's start, nothing named.
    // (That body was already answered, so another change makes the call.)
    await h.enterText(field, '');
    final more = inStudio(
      find.byWidgetPredicate(
        (w) =>
            w is DashIconButton &&
            w.semanticLabel == h.t('modeling.preview.increase'),
      ),
    );
    await show(tester, more);
    await h.tap(more);
    await h.flushTimers();
    body = lastBody(h, 'POST', previewT);
    expect(body['quantity'], 2);
    expect(body.containsKey('doses'), isFalse);
    await h.shot('studio/preview-dose');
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
    expect(find.text('Starting amount and most per size'), findsNothing);
    expect(fieldOf(tester, toppings, 'Large').value, '18');
    await h.shot('studio/dose-by-size');
  });

  testWidgets('DOSE-STU-017 a server from before named stops: the per-size '
      "block reads and saves; the drink's stops are not offered", (
    tester,
  ) async {
    final s = withDoses([toppings], frappeSizes: {'Large': 18});
    registerDoseServerBeforeStops(s.server, s.db);
    final h = await pumpStudio(tester, key: 'frappe', seeded: s);
    await show(tester, block(toppings));
    expect(fieldOf(tester, toppings, 'Large').value, '18');
    expect(
      find.byKey(ValueKey('studio-dose-stops-$toppings')),
      findsNothing,
      reason: 'no stops_source: no named stops on that server',
    );
    expect(
      inStudio(find.byKey(ValueKey('preview-dose-$toppings'))),
      findsOneWidget,
    );
    await h.enterText(sizeField(toppings, 'Regular'), '14');
    await show(tester, saveAmounts(toppings));
    await h.tap(saveAmounts(toppings));
    expect(lastBody(h, 'PUT', doseT), {
      'by_size': {'Regular': 14.0, 'Large': 18.0},
      'max_by_size': <String, Object?>{},
    });
    await h.expectToast('Changes saved');
    expect(fieldOf(tester, toppings, 'Regular').value, '14');
  });

  testWidgets('DOSE-STU-018 the preview of an optional dose: "Not set" and '
      'none sold until an amount is typed', (tester) async {
    final s = withDoses(
      [toppings],
      rule: {
        'min': 0,
        'max': 20,
        'step': 1,
        'default': 16,
        'decimals': 0,
        'unit': 'g',
        'optional': true,
      },
      frappeSizes: {'Regular': 14},
      frappeMost: {'Regular': 15},
    );
    final h = await pumpStudio(tester, key: 'frappe', seeded: s);
    await h.flushTimers();
    final field = inStudio(find.byKey(ValueKey('preview-dose-$toppings')));
    await show(tester, field);
    expect(tester.widget<DashTextInput>(field).placeholder, 'Not set');
    expect(
      inStudio(
        find.text(
          'Optional: none until an amount is set. Opens at 14 g, up to 15 g '
          'for this size.',
        ),
      ),
      findsOneWidget,
    );
    expect(
      inStudio(find.text('Starts at 14 g, up to 15 g for this size.')),
      findsNothing,
    );
    expect(lastBody(h, 'POST', previewT).containsKey('doses'), isFalse);
  });
}
