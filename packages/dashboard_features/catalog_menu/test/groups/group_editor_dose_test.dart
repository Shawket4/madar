// "Sold as an amount" in the choice-group editor (the web's
// dose-section.tsx / group-editor-dose.test.tsx): the switch, the rule the
// till dials inside, the checks the server makes said before the request,
// the two questions asked before amounts are lost, the swap group that is
// never offered the switch, the notes about the option a dose sells, and the
// quiet "Dose 0–20 g" mark in the list.
//
// Seed facts: Toppings adds syrup (three live options; on Caramel Frappé and
// Iced Mocha, sizes Regular / Large), Sweetness has four options that deduct
// nothing, Milk swaps the milk. No seeded group is a dose: a test makes one.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/groups/group_editor_dialog.dart';
import 'package:dashboard_catalog_menu/src/groups/group_usage_dialog.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const String amountT = '/modifier-groups/{gid}/amount';
const String dosesT = '/menu-items/{id}/doses';

Future<DashHarness> openEditor(
  WidgetTester tester,
  String? groupId, {
  Persona persona = Persona.owner,
  ({MockServer server, MockDb db})? seeded,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
}) => pumpGroups(
  tester,
  path: '$groupsPath?edit=${groupId ?? 'new'}',
  persona: persona,
  seeded: seeded,
  size: size,
  locale: locale,
  dark: dark,
);

Finder editor() => find.byType(GroupEditorDialog);
Finder inEditor(Finder f) => find.descendant(of: editor(), matching: f);

Finder field(String label) => inEditor(
  find.byWidgetPredicate((w) => w is DashTextField && w.label == label),
);

DashSwitch doseSwitch(WidgetTester tester) => tester.widget<DashSwitch>(
  inEditor(
    find.byWidgetPredicate(
      (w) => w is DashSwitch && w.semanticLabel == 'Sold as an amount',
    ),
  ),
);

Future<void> flipDose(DashHarness h) => h.tap(
  inEditor(
    find.byWidgetPredicate(
      (w) => w is DashSwitch && w.semanticLabel == 'Sold as an amount',
    ),
  ),
);

/// The dose mark reading [text] inside [scope] (its range is wrapped in
/// direction marks, so the figures stay left to right in Arabic).
Finder badgeIn(Finder scope, String text) => find.descendant(
  of: find.descendant(of: scope, matching: find.byType(DoseBadge)),
  matching: find.textContaining(text),
);

Future<void> save(DashHarness h) =>
    h.tap(inEditor(find.widgetWithText(DashButton, 'Save')));

Map<String, Object?> body(MockCall c) => (c.body! as Map).cast();

/// A server where [groupId] is already a dose (0 to 20 g, starts at 16).
({MockServer server, MockDb db}) withDose(
  String groupId, {
  Map<String, Object?>? rule,
  Map<String, double>? frappeSizes,
}) {
  final s = groupsServer();
  s.db[MenuTables.groups].update(groupId, {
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
  if (frappeSizes != null) {
    final link = s.db[MenuTables.groupLinks]
        .where(
          (l) =>
              l['group_id'] == groupId &&
              l['menu_item_id'] == MenuSeedIds.item('frappe'),
        )
        .single;
    s.db[MenuTables.groupLinks].update(link['id']! as String, {
      'dose_by_size': frappeSizes,
    });
  }
  return s;
}

void main() {
  group('DOSE-GRP the switch and the rule', () {
    testWidgets('DOSE-GRP-001 an ordinary group: the switch is off and asks '
        'nothing; Save writes no rule', (tester) async {
      final h = await openEditor(tester, sweetnessId);
      expect(doseSwitch(tester).value, isFalse);
      expect(
        inEditor(
          find.text(
            'The till shows a dial instead of a list, and each unit deducts '
            "this group's option recipe once.",
          ),
        ),
        findsOneWidget,
      );
      expect(field('Most'), findsNothing);
      await save(h);
      expect(callsTo(h, 'PUT', amountT), isEmpty);
      expect(callsTo(h, 'DELETE', amountT), isEmpty);
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-002 switched on: the group adds ingredients, the '
        'fields show, Save PUTs the rule last and the list wears the mark', (
      tester,
    ) async {
      final h = await openEditor(tester, sweetnessId);
      await flipDose(h);
      expect(doseSwitch(tester).value, isTrue);
      for (final label in ['Least', 'Most', 'Step', 'Starts at', 'Unit']) {
        expect(field(label), findsOneWidget, reason: label);
      }
      expect(inEditor(find.text('Whole numbers')), findsOneWidget);
      expect(inEditor(find.text('One decimal')), findsOneWidget);
      await h.enterText(field('Most'), '20');
      await h.enterText(field('Starts at'), '16');
      await h.enterText(field('Unit'), ' g ');
      await save(h);
      final put = callsTo(h, 'PUT', amountT).single;
      expect(put.path, '/modifier-groups/$sweetnessId/amount');
      expect(body(put), {
        'decimals': 0,
        'default': 16.0,
        'max': 20.0,
        'min': 0.0,
        'step': 1.0,
        'unit': 'g',
        'unit_ar': '',
        'optional': false,
        'stops': <Object?>[],
      });
      // After the group's own write: by then it adds ingredients.
      final patch = callsTo(h, 'PATCH', groupT).single;
      expect(body(patch)['effect'], 'adds');
      expect(
        h.server.calls.indexOf(patch),
        lessThan(h.server.calls.indexOf(put)),
      );
      await h.expectToast('Changes saved');
      expect(editor(), findsNothing);
      expect(badgeIn(rowOf(sweetnessId), 'Dose 0–20 g'), findsOneWidget);
      expect(
        find.descendant(of: rowOf(milkId), matching: find.byType(DoseBadge)),
        findsNothing,
      );
      await h.shot('groups/dose-list');
    });

    testWidgets('DOSE-GRP-003 one decimal: halves are saved as they read', (
      tester,
    ) async {
      final h = await openEditor(tester, sweetnessId);
      await flipDose(h);
      await h.tap(inEditor(find.text('One decimal')));
      await h.enterText(field('Most'), '20');
      await h.enterText(field('Step'), '0.5');
      await h.enterText(field('Starts at'), '17.5');
      await save(h);
      expect(body(callsTo(h, 'PUT', amountT).single), {
        'decimals': 1,
        'default': 17.5,
        'max': 20.0,
        'min': 0.0,
        'step': 0.5,
        'unit_ar': '',
        'optional': false,
        'stops': <Object?>[],
      });
      await h.flushTimers();
      expect(badgeIn(rowOf(sweetnessId), 'Dose 0.0–20.0'), findsOneWidget);
    });

    testWidgets("DOSE-GRP-004 the server's checks, said before the request", (
      tester,
    ) async {
      final h = await openEditor(tester, sweetnessId);
      await flipDose(h);
      await save(h);
      // Most and Starts at are still missing.
      expect(inEditor(find.text('Enter a number.')), findsNWidgets(2));
      expect(h.server.callsTo(groupT, method: 'PATCH'), isEmpty);
      await h.enterText(field('Most'), '20');
      await h.enterText(field('Starts at'), '17.5');
      expect(
        inEditor(
          find.text(
            'Whole numbers only. Choose one decimal above to allow 0.5.',
          ),
        ),
        findsOneWidget,
      );
      await h.enterText(field('Starts at'), '21');
      expect(inEditor(find.text('Must be inside the range.')), findsOneWidget);
      await h.enterText(field('Starts at'), '16');
      await h.enterText(field('Step'), '0');
      expect(inEditor(find.text('Must be above 0.')), findsOneWidget);
      await h.enterText(field('Step'), '1');
      await h.enterText(field('Least'), '30');
      expect(
        inEditor(find.text('Must be at least the least amount.')),
        findsOneWidget,
      );
      await h.enterText(field('Least'), '0');
      await h.enterText(field('Most'), '100001');
      expect(inEditor(find.text('Must be 100,000 or less.')), findsOneWidget);
      await h.enterText(field('Most'), '20');
      await h.enterText(field('Unit'), 'thirteen chars');
      expect(inEditor(find.text('12 characters at most.')), findsOneWidget);
      await save(h);
      expect(callsTo(h, 'PUT', amountT), isEmpty);
      await h.shot('groups/dose-errors');
    });

    testWidgets('DOSE-GRP-005 a swap group is never offered the switch', (
      tester,
    ) async {
      await openEditor(tester, milkId);
      expect(doseSwitch(tester).enabled, isFalse);
      expect(doseSwitch(tester).value, isFalse);
      expect(
        inEditor(
          find.text(
            'A group that swaps an ingredient cannot be sold as an amount.',
          ),
        ),
        findsOneWidget,
      );
    });

    testWidgets('DOSE-GRP-006 while a dose, the group can only add '
        'ingredients', (tester) async {
      final h = await openEditor(
        tester,
        toppingsId,
        seeded: withDose(toppingsId),
      );
      // Pressing "Nothing to stock" does nothing.
      await h.tap(
        inEditor(
          find.bySemanticsLabel('Nothing to stock (just a note or a price)'),
        ),
      );
      await save(h);
      expect(body(callsTo(h, 'PATCH', groupT).single)['effect'], 'adds');
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-008 a dose asks no pick rule; switched off, the '
        'question is back with its old answer', (tester) async {
      // Toppings: "Up to 2".
      final h = await openEditor(tester, toppingsId);
      expect(inEditor(find.text('Customer must pick')), findsOneWidget);
      await flipDose(h);
      expect(inEditor(find.text('Customer must pick')), findsNothing);
      expect(inEditor(find.text('Exactly 1')), findsNothing);
      await flipDose(h);
      expect(inEditor(find.text('Customer must pick')), findsOneWidget);
      // The stored rule was left untouched.
      await save(h);
      final patch = body(callsTo(h, 'PATCH', groupT).single);
      expect((patch['selection_type'], patch['max_selections']), ('multi', 2));
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-007 the option a dose sells: none, and more than '
        'one', (tester) async {
      final many = await openEditor(
        tester,
        toppingsId,
        seeded: withDose(toppingsId),
      );
      expect(
        inEditor(
          find.text(
            'Only the first active option, Caramel drizzle, is sold as the '
            'dose.',
          ),
        ),
        findsOneWidget,
      );
      await many.shot('groups/dose-editor');
      await many.tap(inEditor(find.text('Cancel')));

      await tester.pumpWidget(const SizedBox());
      final none = await openEditor(tester, null);
      await flipDose(none);
      expect(
        inEditor(
          find.text(
            'Add the one option this dose sells, and give it a recipe for '
            'one unit.',
          ),
        ),
        findsOneWidget,
      );
    });
  });

  group('DOSE-GRP a stored dose', () {
    testWidgets('DOSE-GRP-010 opens on its rule; an unchanged rule is not '
        'written again', (tester) async {
      final h = await openEditor(
        tester,
        toppingsId,
        seeded: withDose(toppingsId),
      );
      expect(doseSwitch(tester).value, isTrue);
      expect(tester.widget<DashTextField>(field('Most')).value, '20');
      expect(tester.widget<DashTextField>(field('Starts at')).value, '16');
      expect(tester.widget<DashTextField>(field('Unit')).value, 'g');
      await save(h);
      expect(callsTo(h, 'PUT', amountT), isEmpty);
      expect(callsTo(h, 'DELETE', amountT), isEmpty);
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-011 a changed rule is written', (tester) async {
      final h = await openEditor(
        tester,
        toppingsId,
        seeded: withDose(toppingsId),
      );
      await h.enterText(field('Most'), '24');
      await save(h);
      expect(body(callsTo(h, 'PUT', amountT).single)['max'], 24.0);
      // Same precision: nothing is asked, no item is read for its amounts.
      expect(callsTo(h, 'GET', dosesT), isEmpty);
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-012 switching it off asks first; Cancel keeps it', (
      tester,
    ) async {
      final h = await openEditor(
        tester,
        toppingsId,
        seeded: withDose(toppingsId),
      );
      await flipDose(h);
      expect(find.text('Stop selling Toppings as an amount?'), findsOneWidget);
      expect(
        find.text(
          'The starting amounts set for each size on its items are removed '
          'when you save. The group goes back to an ordinary list of choices.',
        ),
        findsOneWidget,
      );
      await h.shot('groups/dose-off-confirm');
      await h.tap(find.text('Cancel').last);
      expect(doseSwitch(tester).value, isTrue);
      await save(h);
      expect(callsTo(h, 'DELETE', amountT), isEmpty);
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-013 switched off and saved: the rule and the '
        'per-size amounts go', (tester) async {
      final s = withDose(toppingsId, frappeSizes: {'Large': 18});
      final h = await openEditor(tester, toppingsId, seeded: s);
      await flipDose(h);
      await h.tap(find.text('Switch off'));
      expect(doseSwitch(tester).value, isFalse);
      expect(field('Most'), findsNothing);
      // Nothing is sent until Save.
      expect(callsTo(h, 'DELETE', amountT), isEmpty);
      await save(h);
      expect(
        callsTo(h, 'DELETE', amountT).single.path,
        '/modifier-groups/$toppingsId/amount',
      );
      expect(callsTo(h, 'PUT', amountT), isEmpty);
      expect(groupRow(s.db, toppingsId)['amount'], isNull);
      expect(
        s.db[MenuTables.groupLinks]
            .where((l) => l['group_id'] == toppingsId)
            .every((l) => l['dose_by_size'] == null),
        isTrue,
      );
      await h.flushTimers();
      expect(
        find.descendant(
          of: rowOf(toppingsId),
          matching: find.byType(DoseBadge),
        ),
        findsNothing,
      );
    });

    testWidgets('DOSE-GRP-014 a change of decimals asks when an item holds a '
        'per-size amount; Cancel writes nothing', (tester) async {
      final s = withDose(toppingsId, frappeSizes: {'Large': 18});
      final h = await openEditor(tester, toppingsId, seeded: s);
      await h.tap(inEditor(find.text('One decimal')));
      await save(h);
      expect(find.text('Change the decimals of Toppings?'), findsOneWidget);
      expect(
        find.text(
          'Starting amounts set for a size that no longer fit the new '
          'decimals are removed. Those sizes then start at the group\'s '
          'starting amount.',
        ),
        findsOneWidget,
      );
      await h.tap(find.text('Cancel').last);
      expect(callsTo(h, 'PATCH', groupT), isEmpty);
      expect(callsTo(h, 'PUT', amountT), isEmpty);
      expect(editor(), findsOneWidget);

      await save(h);
      await h.tap(find.text('Change and save'));
      expect(body(callsTo(h, 'PUT', amountT).single)['decimals'], 1);
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-015 a change of decimals with no per-size amount '
        'saves without asking', (tester) async {
      final h = await openEditor(
        tester,
        toppingsId,
        seeded: withDose(toppingsId),
      );
      await h.tap(inEditor(find.text('One decimal')));
      await save(h);
      expect(find.text('Change the decimals of Toppings?'), findsNothing);
      expect(body(callsTo(h, 'PUT', amountT).single)['decimals'], 1);
      // It looked: the group's items, then each item's doses.
      expect(callsTo(h, 'GET', dosesT), hasLength(2));
      await h.flushTimers();
    });

    testWidgets('DOSE-GRP-016 the amounts could not be read: it asks rather '
        'than drop them unannounced', (tester) async {
      final s = withDose(toppingsId);
      s.server.fail('GET', dosesT, MockResponse.error(500, 'Internal error'));
      final h = await openEditor(tester, toppingsId, seeded: s);
      await h.tap(inEditor(find.text('One decimal')));
      await save(h);
      expect(find.text('Change the decimals of Toppings?'), findsOneWidget);
      await h.tap(find.text('Cancel').last);
    });
  });

  group('DOSE-GRP refusals', () {
    testWidgets("DOSE-GRP-020 the server refuses the rule: its words, the "
        'dialog stays', (tester) async {
      final s = groupsServer();
      final refused = MockResponse.badRequest(
        'The starting amount must be inside the range',
        code: 'DOSE_RULE_INVALID',
      );
      s.server.fail('PUT', amountT, refused);
      final h = await openEditor(tester, sweetnessId, seeded: s);
      await flipDose(h);
      await h.enterText(field('Most'), '20');
      await h.enterText(field('Starts at'), '16');
      await save(h);
      expect(find.text(h.refusalWords(refused)), findsWidgets);
      expect(editor(), findsOneWidget);
      expect(
        tester
            .widget<DashButton>(
              inEditor(find.widgetWithText(DashButton, 'Save')),
            )
            .loading,
        isFalse,
      );
      await h.flushTimers();
    });

    for (final persona in [Persona.manager, Persona.limited]) {
      testWidgets('DOSE-GRP-021 ${persona.name}: the rule shows, nothing '
          'can be changed', (tester) async {
        final s = withDose(toppingsId);
        s.server.persona = persona;
        final h = await openEditor(
          tester,
          toppingsId,
          persona: persona,
          seeded: s,
        );
        expect(doseSwitch(tester).enabled, isFalse);
        expect(doseSwitch(tester).value, isTrue);
        expect(tester.widget<DashTextField>(field('Most')).enabled, isFalse);
        await flipDose(h);
        expect(find.text('Stop selling Toppings as an amount?'), findsNothing);
        expect(inEditor(find.text('Save')), findsNothing);
      });
    }
  });

  group('DOSE-GRP layouts and languages', () {
    testWidgets('DOSE-GRP-030 phone, Arabic: the section in its words', (
      tester,
    ) async {
      final h = await openEditor(
        tester,
        toppingsId,
        seeded: withDose(toppingsId),
        size: DashSize.phone,
        locale: 'ar',
      );
      expect(find.text('Sold as an amount'), findsNothing);
      expect(doseSwitchAny(tester).value, isTrue);
      await h.shot('groups/dose-editor');
    });

    testWidgets('DOSE-GRP-031 the mark in the list, tablet, Arabic, dark', (
      tester,
    ) async {
      final h = await pumpGroups(
        tester,
        seeded: withDose(toppingsId),
        size: DashSize.tablet,
        locale: 'ar',
        dark: true,
      );
      expect(
        find.descendant(
          of: rowOf(toppingsId),
          matching: find.byType(DoseBadge),
        ),
        findsOneWidget,
      );
      await h.shot('groups/dose-list');
    });
  });
}

/// The dose switch whatever the language: the editor's first switch is the
/// rule's (the options' come after it).
DashSwitch doseSwitchAny(WidgetTester tester) =>
    tester.widgetList<DashSwitch>(inEditor(find.byType(DashSwitch))).first;
