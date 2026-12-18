// The pricing page's "Named stops" section (P3): for the branch in the top
// bar, each dose group's named stops as its dials show them and where they
// come from; the branch's own list (`PUT /branch-dose-stops/{bid}/{gid}`)
// and "Reset to the organisation's" (`DELETE`); how many drinks keep their
// own list there too; nothing at all for an org with no dose group, nor on
// today's production server, from before named stops (review S1: its 404
// is silent).
//
// Seed facts: Zamalek is the branch picked by default; Sweetness is on the
// Turkish coffee. No seeded group is a dose: a test makes one.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/mock/dose_mock.dart'
    show registerDoseServerBeforeStops;
import 'package:dashboard_catalog_menu/src/pricing/branch_dose_stops.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

const String branchStopsT = '/branch-dose-stops';
const String branchStopT = '/branch-dose-stops/{bid}/{gid}';

final String sweetness = MenuSeedIds.group('sweetness');
final String zamalek = SeedIds.zamalek;
final String prefix = 'dose-stops-branch-$zamalek-$sweetness';

Finder k(String suffix) => find.byKey(ValueKey('$prefix-$suffix'));

Finder source(String words) =>
    find.descendant(of: k('source'), matching: find.text(words));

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
  testWidgets('DOSE-BR-001 an org with no dose group: no section', (
    tester,
  ) async {
    final h = await pumpPricing(tester);
    expect(h.server.callsTo(branchStopsT), isNotEmpty);
    expect(find.byKey(BranchDoseStopsSection.sectionKey), findsNothing);
  });

  testWidgets("DOSE-BR-002 the organisation's stops at this branch; the "
      'branch takes its own, then resets', (tester) async {
    final h = await pumpPricing(tester, seeded: sugarPricing());
    expect(find.byKey(BranchDoseStopsSection.sectionKey), findsOneWidget);
    expect(
      find.text(
        "What this branch's dials show for drinks without their own stops.",
      ),
      findsOneWidget,
    );
    expect(source('From the organisation'), findsOneWidget);
    expect(find.text('Sweetness'), findsWidgets);
    await h.tap(k('own'));
    await h.tap(k('add'));
    await h.enterText(k('label-1'), 'Sada');
    await h.enterText(k('amount-1'), '0');
    await h.shot('menu-pricing/dose-stops-branch');
    await h.tap(k('save'));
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
    expect(source('This branch'), findsOneWidget);
    await h.tap(k('reset'));
    expect(h.server.callsTo(branchStopT).last.method, 'DELETE');
    await h.flushTimers();
    expect(source('From the organisation'), findsOneWidget);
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
    await pumpPricing(tester, seeded: s);
    expect(
      find.text('1 drink keeps its own stops, at this branch too.'),
      findsOneWidget,
    );
  });

  testWidgets('DOSE-BR-004 a manager reads, changes nothing', (tester) async {
    await pumpPricing(
      tester,
      persona: Persona.manager,
      seeded: sugarPricing(persona: Persona.manager),
    );
    expect(source('From the organisation'), findsOneWidget);
    expect(k('own'), findsNothing);
  });

  testWidgets('DOSE-BR-005 the server refuses the list: its words', (
    tester,
  ) async {
    final s = sugarPricing();
    final refused = MockResponse.badRequest(
      'Two stops cannot sit on the same amount',
      code: 'DOSE_STOP_INVALID',
    );
    s.server.fail('PUT', branchStopT, refused);
    final h = await pumpPricing(tester, seeded: s);
    await h.tap(k('own'));
    await h.tap(k('save'));
    expect(find.text(h.refusalWords(refused)), findsWidgets);
    expect(tester.widget<DashButton>(k('save')).loading, isFalse);
    await h.flushTimers();
  });

  testWidgets('DOSE-BR-006 phone, Arabic', (tester) async {
    final h = await pumpPricing(
      tester,
      seeded: sugarPricing(),
      size: DashSize.phone,
      locale: 'ar',
    );
    expect(source('من المؤسسة'), findsOneWidget);
    await h.shot('menu-pricing/dose-stops-branch');
  });

  testWidgets('DOSE-BR-007 a server from before named stops: its 404 is '
      'silent, no error and no Retry', (tester) async {
    final s = sugarPricing();
    registerDoseServerBeforeStops(s.server, s.db);
    final h = await pumpPricing(tester, seeded: s);
    expect(h.server.callsTo(branchStopsT), isNotEmpty);
    expect(find.byKey(BranchDoseStopsSection.sectionKey), findsNothing);
    expect(find.widgetWithText(DashButton, h.t('common.retry')), findsNothing);
    expect(find.text(h.t('errors.notFound')), findsNothing);
  });

  testWidgets('DOSE-BR-008 any other failure says so, with Retry', (
    tester,
  ) async {
    final s = sugarPricing();
    s.server.fail('GET', branchStopsT, MockResponse.error(500, 'boom'));
    final h = await pumpPricing(tester, seeded: s);
    expect(find.byKey(BranchDoseStopsSection.sectionKey), findsOneWidget);
    final retry = find.descendant(
      of: find.byKey(BranchDoseStopsSection.sectionKey),
      matching: find.widgetWithText(DashButton, h.t('common.retry')),
    );
    expect(retry, findsOneWidget);
    await h.tap(retry);
    await h.flushTimers();
    expect(source('From the organisation'), findsOneWidget);
  });
}
