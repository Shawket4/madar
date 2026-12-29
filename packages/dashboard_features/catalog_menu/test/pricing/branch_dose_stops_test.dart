// Pricing's "Named stops" tab: for the branch in the top bar, each dose's named
// stops as its dials show them and where they come from. The branch's own list
// (`PUT /branch-dose-stops/{bid}/{gid}`) and going back (`DELETE`) are drafts
// of the page, written by its one Save. No tab for a shop with no dose, for all
// branches, nor on a server from before named stops (its 404 is silent).
//
// Seed facts: Zamalek is the branch picked by default; Sweetness is on the
// Turkish coffee. No seeded group is a dose: a test makes one.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/mock/dose_mock.dart'
    show registerDoseServerBeforeStops;
import 'package:dashboard_catalog_menu/src/pricing/branch_dose_stops.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart' show button, onSaveBar, saveBar;
import 'support.dart';

const String branchStopsT = '/branch-dose-stops';
const String branchStopT = '/branch-dose-stops/{bid}/{gid}';

final String sweetness = MenuSeedIds.group('sweetness');
final String zamalek = SeedIds.zamalek;
final String prefix = 'dose-stops-branch-$sweetness';

const String stopsPath = '$pricingPath?tab=stops';

Finder tab(DashHarness h) => find.text(h.t('menu.dose.stops.title'));

Finder k(String suffix) => find.byKey(ValueKey('$prefix-$suffix'));

Finder source(String words) => find.byWidgetPredicate(
  (w) => w is Text && w.key == ValueKey('$prefix-source') && w.data == words,
);

/// Sweetness as the sugar dial with the organisation's Mazboot.
({MockServer server, MockDb db}) sugarPricing({
  Persona persona = Persona.owner,
}) {
  final s = pricingServer(persona: persona);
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
      'stops': [
        {'label': 'Mazboot', 'label_ar': 'مظبوط', 'amount': 1.0},
      ],
    },
  });
  return s;
}

Map<String, Object?> body(MockCall c) => (c.body! as Map).cast();

void main() {
  testWidgets('DOSE-BR-001 a shop with no dose has no such tab', (
    tester,
  ) async {
    final h = await pumpPricing(tester);
    expect(h.server.callsTo(branchStopsT), isNotEmpty);
    expect(tab(h), findsNothing);
    expect(find.byType(BranchDoseStopsPanel), findsNothing);
  });

  testWidgets("DOSE-BR-002 the organisation's stops at this branch; the "
      "branch takes its own with the page's Save, then goes back", (
    tester,
  ) async {
    final h = await pumpPricing(tester, seeded: sugarPricing());
    await h.tap(tab(h).first);
    expect(source(h.t('menu.dose.stops.fromOrg')), findsOneWidget);
    expect(find.text('Sweetness'), findsWidgets);
    expect(saveBar, findsNothing);
    await h.tap(k('own'));
    await h.tap(k('add'));
    await h.enterText(k('label-1'), 'Sada');
    await h.enterText(k('amount-1'), '0');
    // Nothing is written before Save.
    expect(h.server.callsTo(branchStopT), isEmpty);
    await h.tap(onSaveBar(h.t('common.save')));
    await h.settle();
    final put = h.server.callsTo(branchStopT).single;
    expect(
      (put.method, put.path),
      ('PUT', '/branch-dose-stops/$zamalek/$sweetness'),
    );
    expect(body(put), {
      'stops': [
        {'amount': 0.0, 'label': 'Sada'},
        {'amount': 1.0, 'label': 'Mazboot', 'label_ar': 'مظبوط'},
      ],
    });
    await h.flushTimers();
    expect(source(h.t('menu.dose.stops.fromBranch')), findsOneWidget);
    await h.tap(k('reset'));
    await h.tap(onSaveBar(h.t('common.save')));
    await h.settle();
    expect(h.server.callsTo(branchStopT).last.method, 'DELETE');
    await h.flushTimers();
    expect(source(h.t('menu.dose.stops.fromOrg')), findsOneWidget);
  });

  testWidgets('DOSE-BR-003 drinks with their own list are counted: theirs '
      'wins here too', (tester) async {
    final s = sugarPricing();
    s.db[MenuTables.itemDoseStops].insert({
      'org_id': SeedIds.sabahOrg,
      'menu_item_id': MenuSeedIds.item('turkish'),
      'group_id': sweetness,
      'stops': const <Object?>[],
    });
    final h = await pumpPricing(tester, seeded: s, path: stopsPath);
    expect(
      find.textContaining(h.t('menu.dose.stops.drinksWithOwn', count: 1)),
      findsOneWidget,
    );
  });

  testWidgets('DOSE-BR-004 without menu.items.edit: not theirs to open', (
    tester,
  ) async {
    await pumpPricing(
      tester,
      persona: Persona.manager,
      seeded: sugarPricing(persona: Persona.manager),
      path: stopsPath,
    );
    // The page asks for `menu.items.edit`, as on the web.
    expect(find.text('Not available on this account'), findsOneWidget);
    expect(k('own'), findsNothing);
  });

  testWidgets('DOSE-BR-005 the server refuses the list: its words, and what '
      'was typed stays', (tester) async {
    final s = sugarPricing();
    final refused = MockResponse.badRequest(
      'Two stops cannot sit on the same amount',
      code: 'DOSE_STOP_INVALID',
    );
    s.server.fail('PUT', branchStopT, refused);
    final h = await pumpPricing(tester, seeded: s, path: stopsPath);
    await h.tap(k('own'));
    await h.tap(onSaveBar(h.t('common.save')));
    await h.settle();
    expect(find.text(h.refusalWords(refused)), findsWidgets);
    expect(saveBar, findsOneWidget);
    expect(k('label-0'), findsOneWidget);
    await h.flushTimers();
  });

  testWidgets('a stop changed while the save runs stays, still to be saved', (
    tester,
  ) async {
    final h = await pumpPricing(
      tester,
      seeded: sugarPricing(),
      path: stopsPath,
    );
    await h.tap(k('own'));
    await h.enterText(k('label-0'), 'Ziada');
    final gate = h.server.hold('PUT', branchStopT);
    await h.tap(onSaveBar(h.t('common.save')));
    await h.enterText(k('label-0'), 'Mazboot 2');
    gate.release();
    await h.settle();
    await h.flushTimers();
    await h.tap(onSaveBar(h.t('common.save')));
    await h.settle();
    final labels = [
      for (final c in h.server.callsTo(branchStopT, method: 'PUT'))
        ((body(c)['stops']! as List).first as Map)['label'],
    ];
    expect(labels, ['Ziada', 'Mazboot 2']);
    await h.flushTimers();
    expect(saveBar, findsNothing);
  });

  testWidgets('DOSE-BR-006 phone, Arabic', (tester) async {
    final h = await pumpPricing(
      tester,
      seeded: sugarPricing(),
      size: DashSize.phone,
      locale: 'ar',
      path: stopsPath,
    );
    expect(source(h.t('menu.dose.stops.fromOrg')), findsOneWidget);
    await h.shot('menu-pricing/dose-stops-branch');
  });

  testWidgets('DOSE-BR-007 a server from before named stops: its 404 is '
      'silent, no tab', (tester) async {
    final s = sugarPricing();
    registerDoseServerBeforeStops(s.server, s.db);
    final h = await pumpPricing(tester, seeded: s);
    expect(h.server.callsTo(branchStopsT), isNotEmpty);
    expect(tab(h), findsNothing);
    expect(find.text(h.t('errors.notFound')), findsNothing);
  });

  testWidgets('DOSE-BR-008 any other failure says so, with Retry', (
    tester,
  ) async {
    final s = sugarPricing();
    s.server.fail('GET', branchStopsT, MockResponse.error(500, 'boom'));
    final h = await pumpPricing(tester, seeded: s, path: stopsPath);
    await h.tap(button(h.t('common.retry')));
    await h.flushTimers();
    expect(source(h.t('menu.dose.stops.fromOrg')), findsOneWidget);
  });

  testWidgets('DOSE-BR-009 all branches: the stops are a branch\'s, no tab', (
    tester,
  ) async {
    final h = await pumpPricing(
      tester,
      seeded: sugarPricing(),
      allBranches: true,
    );
    expect(tab(h), findsNothing);
  });
}
