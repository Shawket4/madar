// A drink's own named stops in the item studio's dose block (P3): the stops
// its dial shows and where they come from ("From the organisation", "This
// drink", "No named stops"), "Give this drink its own stops" seeded with
// what it shows, Save (`PUT …/doses/{gid}/stops`, the whole list, `[]`
// names none), Cancel while there is a draft, "Remove this drink's own
// stops" (`DELETE`, worded so: the drink may then follow a branch's list),
// and a reader who may not edit.
//
// Seed facts: Turkish coffee carries Sweetness; no seeded group is a dose,
// so each test makes Sweetness Sash's sugar dial.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const String stopsT = '/menu-items/{id}/doses/{gid}/stops';

final String sweetness = MenuSeedIds.group('sweetness');
final String turkish = item('turkish');
final String prefix = 'dose-stops-drink-$turkish-$sweetness';

Finder k(String suffix) => find.byKey(ValueKey('$prefix-$suffix'));

/// Sweetness as the sugar dial (0 to 4 tsp in halves) with [stops].
({MockServer server, MockDb db}) sugarStudio({
  List<Map<String, Object?>> stops = const [
    {'label': 'Sada', 'label_ar': 'سادة', 'amount': 0.0},
    {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1.0},
  ],
  Persona persona = Persona.owner,
}) {
  final s = studioServer(persona: persona);
  s.db[MenuTables.groups].update(sweetness, {
    'effect': 'adds',
    'amount': {
      'min': 0.0,
      'max': 4.0,
      'step': 0.5,
      'default': 0.0,
      'decimals': 1,
      'unit': 'tsp',
      'optional': true,
      'stops': stops,
    },
  });
  return s;
}

Finder source(String words) =>
    find.descendant(of: k('source'), matching: find.text(words));

/// A stop read in the panel ("Mazboot · 1.0 tsp", figures kept left to
/// right).
Finder chip(String name, String amount) => find.descendant(
  of: find.byKey(ValueKey(prefix)),
  matching: find.text('$name · \u2066$amount tsp\u2069'),
);

Future<void> show(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pumpAndSettle();
}

Map<String, Object?> body(MockCall c) => (c.body! as Map).cast();

void main() {
  testWidgets("DOSE-STU-STOP-001 the organisation's stops; the drink takes "
      'its own, seeded with them, and then says so', (tester) async {
    final h = await pumpStudio(tester, key: 'turkish', seeded: sugarStudio());
    await show(tester, find.byKey(ValueKey(prefix)));
    expect(source('From the organisation'), findsOneWidget);
    expect(chip('Sada', '0.0'), findsOneWidget);
    expect(chip('Mazboot', '1.0'), findsOneWidget);
    expect(
      find.text("This drink's own stops win at every branch."),
      findsOneWidget,
    );
    expect(k('reset'), findsNothing);
    await h.tap(k('own'));
    expect(
      tester.widget<DashTextField>(k('label-1')).value,
      'Mazboot',
      reason: 'seeded with what it shows',
    );
    await h.tap(k('add'));
    await h.enterText(k('label-2'), 'Ziyada');
    await h.enterText(k('ar-2'), 'زيادة');
    await h.enterText(k('amount-2'), '2');
    await h.shot('studio/dose-stops-drink');
    await h.tap(k('save'));
    final put = h.server.callsTo(stopsT).single;
    expect(put.method, 'PUT');
    expect(body(put), {
      'stops': [
        {'amount': 0.0, 'label': 'Sada', 'label_ar': 'سادة'},
        {'amount': 1.0, 'label': 'Mazboot', 'label_ar': 'مظبوط'},
        {'amount': 2.0, 'label': 'Ziyada', 'label_ar': 'زيادة'},
      ],
    });
    await h.flushTimers();
    expect(source('This drink'), findsOneWidget);
    expect(tester.widget<DashTextField>(k('label-2')).value, 'Ziyada');
    expect(k('reset'), findsOneWidget);
    // Nothing changed since: nothing to save.
    expect(tester.widget<DashButton>(k('save')).onPressed, isNull);
  });

  testWidgets("DOSE-STU-STOP-002 a drink's own list: checked before the "
      "request, then reset to the organisation's", (tester) async {
    final s = sugarStudio();
    s.db[MenuTables.itemDoseStops].insert({
      'org_id': SeedIds.sabahOrg,
      'menu_item_id': turkish,
      'group_id': sweetness,
      'stops': [
        {'label': 'Plain', 'amount': 0.0},
      ],
    });
    final h = await pumpStudio(tester, key: 'turkish', seeded: s);
    await show(tester, find.byKey(ValueKey(prefix)));
    expect(source('This drink'), findsOneWidget);
    await h.enterText(k('amount-0'), '0.7');
    await h.tap(k('save'));
    expect(find.text("Must be on the dial's step of 0.5."), findsOneWidget);
    expect(h.server.callsTo(stopsT), isEmpty);
    await h.tap(k('reset'));
    expect(h.server.callsTo(stopsT).single.method, 'DELETE');
    await h.flushTimers();
    expect(source('From the organisation'), findsOneWidget);
    expect(chip('Mazboot', '1.0'), findsOneWidget);
  });

  testWidgets('DOSE-STU-STOP-003 no stops anywhere: the drink names none of '
      'its own with an empty list', (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'turkish',
      seeded: sugarStudio(stops: const []),
    );
    await show(tester, find.byKey(ValueKey(prefix)));
    expect(source('No named stops'), findsOneWidget);
    await h.tap(k('own'));
    expect(k('label-0'), findsNothing);
    // Cancel closes it without a write.
    await h.tap(k('cancel'));
    expect(k('own'), findsOneWidget);
    await h.tap(k('own'));
    await h.tap(k('save'));
    expect(body(h.server.callsTo(stopsT).single), {'stops': <Object?>[]});
    await h.flushTimers();
    expect(source('This drink'), findsOneWidget);
  });

  testWidgets('DOSE-STU-STOP-004 a manager reads the stops and changes '
      'nothing', (tester) async {
    await pumpStudio(
      tester,
      key: 'turkish',
      persona: Persona.manager,
      seeded: sugarStudio(persona: Persona.manager),
    );
    await show(tester, find.byKey(ValueKey(prefix)));
    expect(chip('Mazboot', '1.0'), findsOneWidget);
    expect(k('own'), findsNothing);
    expect(k('save'), findsNothing);
  });

  testWidgets('DOSE-STU-STOP-005 phone, Arabic: the stops in their Arabic '
      'names', (tester) async {
    final h = await pumpStudio(
      tester,
      key: 'turkish',
      seeded: sugarStudio(),
      size: DashSize.phone,
      locale: 'ar',
    );
    await show(tester, find.byKey(ValueKey(prefix)));
    expect(source('من المؤسسة'), findsOneWidget);
    expect(chip('مظبوط', '1.0'), findsOneWidget);
    await h.shot('studio/dose-stops-drink');
  });

  testWidgets("DOSE-STU-STOP-006 the drink's own list: Cancel undoes an edit "
      'without a write', (tester) async {
    final s = sugarStudio();
    s.db[MenuTables.itemDoseStops].insert({
      'org_id': SeedIds.sabahOrg,
      'menu_item_id': turkish,
      'group_id': sweetness,
      'stops': [
        {'label': 'Plain', 'amount': 0.0},
      ],
    });
    final h = await pumpStudio(tester, key: 'turkish', seeded: s);
    await show(tester, find.byKey(ValueKey(prefix)));
    expect(k('cancel'), findsNothing, reason: 'nothing to undo yet');
    await h.enterText(k('label-0'), 'Sada');
    expect(k('cancel'), findsOneWidget);
    await h.tap(k('cancel'));
    expect(tester.widget<DashTextField>(k('label-0')).value, 'Plain');
    expect(k('cancel'), findsNothing);
    expect(tester.widget<DashButton>(k('save')).onPressed, isNull);
    expect(h.server.callsTo(stopsT), isEmpty);
  });

  testWidgets("DOSE-STU-STOP-007 the reset promises no organisation's list: "
      "\"Remove this drink's own stops\" and where the dial goes then", (
    tester,
  ) async {
    final s = sugarStudio();
    s.db[MenuTables.itemDoseStops].insert({
      'org_id': SeedIds.sabahOrg,
      'menu_item_id': turkish,
      'group_id': sweetness,
      'stops': const <Object?>[],
    });
    final h = await pumpStudio(tester, key: 'turkish', seeded: s);
    await show(tester, find.byKey(ValueKey(prefix)));
    expect(
      find.descendant(
        of: k('reset'),
        matching: find.text("Remove this drink's own stops"),
      ),
      findsOneWidget,
    );
    expect(find.text("Reset to the organisation's"), findsNothing);
    expect(
      find.text(
        "The drink then shows the branch's stops where a branch has its own, "
        "else the organisation's.",
      ),
      findsOneWidget,
    );
    await h.tap(k('reset'));
    expect(h.server.callsTo(stopsT).single.method, 'DELETE');
    await h.flushTimers();
    expect(k('reset-help'), findsNothing);
  });
}
