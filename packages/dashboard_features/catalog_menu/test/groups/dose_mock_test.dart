// The dose editor's mock handlers against the backend's rules
// (MadarRust src/menu/dose.rs): the gates, what a rule must hold, the 409 for
// a swap group, state across calls, the per-size amounts a new rule drops,
// the deducted-twice flag, and the named stops at three levels (the
// organisation's on the rule, a branch's, a drink's) with the sugar preset,
// and the unit's Arabic word; and today's production server, from before
// named stops (review S1).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/mock/dose_mock.dart'
    show registerDoseServerBeforeStops;
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Future<ApiException> refused(Future<Object?> f) async {
  try {
    await f;
  } on ApiException catch (e) {
    return e;
  }
  fail('expected a refusal');
}

const _rule = GroupAmount(min: 0, max: 20, step: 1, default_: 16, unit: ' g ');

void main() {
  late ({MockServer server, MockDb db}) s;
  late DashboardApi api;
  final frappe = MenuSeedIds.item('frappe');
  final mocha = MenuSeedIds.item('iced_mocha');
  final latte = MenuSeedIds.item('latte');

  setUp(() {
    s = groupsServer();
    api = DashboardApi(s.server);
  });

  Future<GroupOut> listed(String id) async => (await api.menu.listGroups(
    orgId: SeedIds.sabahOrg,
  )).firstWhere((g) => g.id == id);

  test('no group is a dose until one is made', () async {
    final groups = await api.menu.listGroups(orgId: SeedIds.sabahOrg);
    expect(groups.every((g) => g.amount == null), isTrue);
    expect(await api.menu.getMenuItemDoses(id: frappe), isEmpty);
  });

  test(
    'PUT amount stores the rule tidied; the list and the items carry it',
    () async {
      final saved = await api.menu.putModifierGroupAmount(
        gid: toppingsId,
        body: _rule,
      );
      expect(saved.toJson(), {
        'decimals': 0,
        'default': 16.0,
        'max': 20.0,
        'min': 0.0,
        'step': 1.0,
        'unit': 'g',
        // Always answered: none sent, none stored.
        'optional': false,
        'stops': <Object?>[],
      });
      expect((await listed(toppingsId)).amount?.max, 20);
      final doses = await api.menu.getMenuItemDoses(id: frappe);
      expect(doses, hasLength(1));
      final d = doses.single;
      expect((d.groupId, d.groupName), (toppingsId, 'Toppings'));
      // `option_of`: the first live option.
      expect(d.optionName, 'Caramel drizzle');
      expect(d.bySize, isEmpty);
      expect(d.rule.default_, 16);
      // An item the group is not on has no dose.
      expect(await api.menu.getMenuItemDoses(id: latte), isEmpty);
    },
  );

  test('a rule that does not hold together is 400 DOSE_RULE_INVALID', () async {
    for (final bad in const [
      GroupAmount(max: 20, default_: 16, min: -1),
      GroupAmount(max: 4, default_: 6, min: 8),
      GroupAmount(max: 100001, default_: 16),
      GroupAmount(max: 20, default_: 16, step: 0),
      GroupAmount(max: 20, default_: 21),
      GroupAmount(max: 20, default_: 17.5),
      GroupAmount(max: 20, default_: 17.55, decimals: 1),
      GroupAmount(max: 20, default_: 16, decimals: 2),
      GroupAmount(max: 20, default_: 16, unit: 'thirteen chars'),
    ]) {
      final e = await refused(
        api.menu.putModifierGroupAmount(gid: toppingsId, body: bad),
      );
      expect((e.status, e.code), (400, 'DOSE_RULE_INVALID'), reason: '$bad');
    }
    expect((await listed(toppingsId)).amount, isNull);
  });

  test('a swap group is 409 DOSE_GROUP_SWAPS; an unknown group 404', () async {
    final e = await refused(
      api.menu.putModifierGroupAmount(gid: milkId, body: _rule),
    );
    expect((e.status, e.code), (409, 'DOSE_GROUP_SWAPS'));
    final missing = await refused(
      api.menu.putModifierGroupAmount(gid: SeedIds.sabahOrg, body: _rule),
    );
    expect(missing.status, 404);
  });

  test(
    'the gates: reading needs menu.items.read, writing menu.items.edit',
    () async {
      final manager = DashboardApi((s.server..persona = Persona.manager));
      final e = await refused(
        manager.menu.putModifierGroupAmount(gid: toppingsId, body: _rule),
      );
      expect(e.status, 403);
      expect(
        (await refused(
          manager.menu.deleteModifierGroupAmount(gid: toppingsId),
        )).status,
        403,
      );
      expect(
        (await refused(
          manager.menu.putMenuItemDose(
            id: frappe,
            gid: toppingsId,
            body: const ItemDoseInput(bySize: {}),
          ),
        )).status,
        403,
      );
    },
  );

  group('the starting amount per size', () {
    setUp(() => api.menu.putModifierGroupAmount(gid: toppingsId, body: _rule));

    test('PUT replaces what was stored and answers the doses', () async {
      var doses = await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(bySize: {'Regular': 14, 'Large': 18}),
      );
      expect(doses.single.bySize, {'Regular': 14.0, 'Large': 18.0});
      doses = await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(bySize: {'Large': 19}),
      );
      expect(doses.single.bySize, {'Large': 19.0});
      // Kept per item: the other item of the group has none.
      expect(
        (await api.menu.getMenuItemDoses(id: mocha)).single.bySize,
        isEmpty,
      );
    });

    test('an unknown size, an amount outside the rule, a group not on the '
        'item', () async {
      Future<ApiException> put(String item, Map<String, double> sizes) =>
          refused(
            api.menu.putMenuItemDose(
              id: item,
              gid: toppingsId,
              body: ItemDoseInput(bySize: sizes),
            ),
          );
      expect((await put(frappe, {'Jumbo': 14})).status, 400);
      final range = await put(frappe, {'Large': 21});
      expect((range.status, range.code), (400, 'DOSE_RULE_INVALID'));
      final places = await put(frappe, {'Large': 17.5});
      expect((places.status, places.code), (400, 'DOSE_RULE_INVALID'));
      final other = await put(latte, {'Large': 14});
      expect((other.status, other.code), (400, 'DOSE_GROUP_NOT_ON_ITEM'));
    });

    test('a new range drops the amounts outside it; a new precision drops '
        'them all', () async {
      Future<void> sizes() => api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(bySize: {'Regular': 6, 'Large': 18}),
      );
      await sizes();
      await api.menu.putModifierGroupAmount(
        gid: toppingsId,
        body: const GroupAmount(min: 8, max: 20, default_: 16),
      );
      expect((await api.menu.getMenuItemDoses(id: frappe)).single.bySize, {
        'Large': 18.0,
      });
      await api.menu.putModifierGroupAmount(
        gid: toppingsId,
        body: const GroupAmount(min: 8, max: 20, default_: 16, decimals: 1),
      );
      expect(
        (await api.menu.getMenuItemDoses(id: frappe)).single.bySize,
        isEmpty,
      );
    });

    test('max_by_size: stored and answered; sent it replaces, left out it '
        'stays', () async {
      var doses = await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(
          bySize: {'Large': 18},
          maxBySize: {'Regular': 16, 'Large': 19},
        ),
      );
      expect(doses.single.bySize, {'Large': 18.0});
      expect(doses.single.maxBySize, {'Regular': 16.0, 'Large': 19.0});
      // An editor that predates it: the ceilings stay.
      doses = await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(bySize: {'Large': 17}),
      );
      expect(doses.single.maxBySize, {'Regular': 16.0, 'Large': 19.0});
      doses = await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(bySize: {'Large': 17}, maxBySize: {}),
      );
      expect(doses.single.maxBySize, isEmpty);
      expect(
        (await api.menu.getMenuItemDoses(id: mocha)).single.maxBySize,
        isEmpty,
      );
    });

    test('a ceiling outside the rule, and a size that starts above its '
        'ceiling', () async {
      Future<ApiException> put(
        Map<String, double> sizes,
        Map<String, double> most,
      ) => refused(
        api.menu.putMenuItemDose(
          id: frappe,
          gid: toppingsId,
          body: ItemDoseInput(bySize: sizes, maxBySize: most),
        ),
      );
      expect((await put({}, {'Jumbo': 14})).status, 400);
      for (final bad in [
        await put({}, {'Large': 21}),
        await put({}, {'Large': 17.5}),
        // Its own start is above it.
        await put({'Large': 18}, {'Large': 17}),
        // No start of its own: it starts at the default, 16.
        await put({}, {'Large': 15}),
      ]) {
        expect((bad.status, bad.code), (400, 'DOSE_RULE_INVALID'));
      }
      // The stored ceiling holds a later start too, when it is left out.
      await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(bySize: {}, maxBySize: {'Large': 17}),
      );
      final later = await refused(
        api.menu.putMenuItemDose(
          id: frappe,
          gid: toppingsId,
          body: const ItemDoseInput(bySize: {'Large': 18}),
        ),
      );
      expect((later.status, later.code), (400, 'DOSE_RULE_INVALID'));
    });

    test('a new range drops the ceilings outside it; DELETE amount drops '
        'them all', () async {
      await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(
          bySize: {'Regular': 6},
          maxBySize: {'Regular': 7, 'Large': 18},
        ),
      );
      await api.menu.putModifierGroupAmount(
        gid: toppingsId,
        body: const GroupAmount(min: 8, max: 20, default_: 16),
      );
      var dose = (await api.menu.getMenuItemDoses(id: frappe)).single;
      expect(dose.bySize, isEmpty);
      expect(dose.maxBySize, {'Large': 18.0});
      await api.menu.deleteModifierGroupAmount(gid: toppingsId);
      await api.menu.putModifierGroupAmount(gid: toppingsId, body: _rule);
      dose = (await api.menu.getMenuItemDoses(id: frappe)).single;
      expect(dose.maxBySize, isEmpty);
    });

    test('DELETE amount: an ordinary group again, the amounts gone', () async {
      await api.menu.putMenuItemDose(
        id: frappe,
        gid: toppingsId,
        body: const ItemDoseInput(bySize: {'Large': 18}),
      );
      await api.menu.deleteModifierGroupAmount(gid: toppingsId);
      expect((await listed(toppingsId)).amount, isNull);
      expect(await api.menu.getMenuItemDoses(id: frappe), isEmpty);
      // Made a dose again: nothing left over.
      await api.menu.putModifierGroupAmount(gid: toppingsId, body: _rule);
      expect(
        (await api.menu.getMenuItemDoses(id: frappe)).single.bySize,
        isEmpty,
      );
    });
  });

  test(
    'doubles_up: the drink\'s own recipe holds what the dose deducts',
    () async {
      // Extras' first option, Extra shot, deducts House espresso blend (a
      // coffee bean); the latte's own recipe holds the same beans.
      await api.menu.putModifierGroupAmount(gid: extrasId, body: _rule);
      final all = await api.menu.getMenuItemDoses(id: latte);
      final latteDose = all.single;
      expect(latteDose.optionName, 'Extra shot');
      expect(latteDose.doublesUp, isTrue);
      // Sweetness' options deduct nothing, so nothing can go out twice.
      await api.menu.putModifierGroupAmount(gid: sweetnessId, body: _rule);
      final turkish = await api.menu.getMenuItemDoses(
        id: MenuSeedIds.item('turkish'),
      );
      expect(turkish.single.doublesUp, isFalse);
      expect((await listed(sweetnessId)).effect, 'adds', reason: 'a dose adds');
    },
  );

  group('named stops', () {
    // Sweetness on the Turkish coffee, as one shop's sugar: 0 to 4 tsp in
    // halves, optional.
    const sugar = GroupAmount(
      min: 0,
      max: 4,
      step: 0.5,
      default_: 0,
      decimals: 1,
      unit: 'tsp',
    );
    const sada = DoseStop(label: ' Sada ', labelAr: ' سادة ', amount: 0);
    const mazboot = DoseStop(label: 'Mazboot', labelAr: 'مظبوط', amount: 1);
    final turkish = MenuSeedIds.item('turkish');
    final zamalek = SeedIds.zamalek;
    final maadi = SeedIds.maadi;
    List<Object?> json(List<DoseStop> stops) => [
      for (final x in stops) x.toJson(),
    ];

    test('the rule carries optional and the organisation\'s stops: tidied, '
        'least first, kept when a save leaves them out, [] clears', () async {
      final saved = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: GroupAmount(
          min: sugar.min,
          max: sugar.max,
          step: sugar.step,
          default_: sugar.default_,
          decimals: sugar.decimals,
          unit: sugar.unit,
          optional: true,
          stops: const [mazboot, sada],
        ),
      );
      expect(saved.optional, isTrue);
      expect(json(saved.stops!), [
        {'amount': 0.0, 'label': 'Sada', 'label_ar': 'سادة'},
        {'amount': 1.0, 'label': 'Mazboot', 'label_ar': 'مظبوط'},
      ]);
      // An older editor's save (no optional, no stops) keeps both.
      final older = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: sugar,
      );
      expect((older.optional, older.stops?.length), (true, 2));
      expect((await listed(sweetnessId)).amount?.stops, hasLength(2));
      // The item's dose says where its dial's names come from.
      final dose = (await api.menu.getMenuItemDoses(id: turkish)).single;
      expect((dose.stopsSource, dose.stops?.length), ('organisation', 2));
      expect(dose.rule.optional, isTrue);
      // `[]` clears them.
      final cleared = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: GroupAmount(
          max: 4,
          step: 0.5,
          default_: 0,
          decimals: 1,
          stops: const [],
        ),
      );
      expect(cleared.stops, isEmpty);
      expect(
        (await api.menu.getMenuItemDoses(id: turkish)).single.stopsSource,
        'none',
      );
    });

    test('the unit\'s Arabic word: trimmed and answered when set, kept when a '
        'save leaves it out (or sends null), "" clears it, 12 characters at '
        'most; the item\'s dose and the list carry it', () async {
      GroupAmount rule({String? unitAr, Set<String> nulls = const {}}) =>
          GroupAmount(
            min: sugar.min,
            max: sugar.max,
            step: sugar.step,
            default_: sugar.default_,
            decimals: sugar.decimals,
            unit: sugar.unit,
            unitAr: unitAr,
            explicitNulls: nulls,
          );
      // None sent, none stored: not answered.
      final plain = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: rule(),
      );
      expect(plain.toJson().containsKey('unit_ar'), isFalse);
      final saved = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: rule(unitAr: ' معلقة '),
      );
      expect(saved.unitAr, 'معلقة');
      expect((await listed(sweetnessId)).amount?.unitAr, 'معلقة');
      expect(
        (await api.menu.getMenuItemDoses(id: turkish)).single.rule.unitAr,
        'معلقة',
      );
      // An older editor's save (no unit_ar), or an explicit null: kept.
      expect(
        (await api.menu.putModifierGroupAmount(
          gid: sweetnessId,
          body: rule(),
        )).unitAr,
        'معلقة',
      );
      expect(
        (await api.menu.putModifierGroupAmount(
          gid: sweetnessId,
          body: rule(nulls: const {'unit_ar'}),
        )).unitAr,
        'معلقة',
      );
      // Too long: refused, the stored word stays.
      final e = await refused(
        api.menu.putModifierGroupAmount(
          gid: sweetnessId,
          body: rule(unitAr: 'ثلاثة عشر حرف'),
        ),
      );
      expect((e.status, e.code), (400, 'DOSE_RULE_INVALID'));
      expect((await listed(sweetnessId)).amount?.unitAr, 'معلقة');
      // "" (or only spaces) clears it.
      final cleared = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: rule(unitAr: '  '),
      );
      expect(cleared.toJson().containsKey('unit_ar'), isFalse);
      expect(cleared.unit, 'tsp');
      // Switching the dose off forgets it with the rest of the rule.
      await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: rule(unitAr: 'معلقة'),
      );
      await api.menu.deleteModifierGroupAmount(gid: sweetnessId);
      final again = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: rule(),
      );
      expect(again.unitAr, isNull);
    });

    test('a list that cannot be saved is 400 DOSE_STOP_INVALID at every '
        'level, and nothing changes', () async {
      await api.menu.putModifierGroupAmount(gid: sweetnessId, body: sugar);
      for (final bad in const [
        [DoseStop(label: 'Too much', amount: 4.5)],
        [DoseStop(label: 'Off the step', amount: 0.7)],
        [DoseStop(label: 'Finer than the dial', amount: 0.25)],
        [DoseStop(label: '  ', amount: 1)],
        [DoseStop(label: 'A', amount: 1), DoseStop(label: 'B', amount: 1)],
      ]) {
        final rule = await refused(
          api.menu.putModifierGroupAmount(
            gid: sweetnessId,
            body: GroupAmount(
              max: 4,
              step: 0.5,
              default_: 0,
              decimals: 1,
              stops: bad,
            ),
          ),
        );
        expect((rule.status, rule.code), (400, 'DOSE_STOP_INVALID'));
        final drink = await refused(
          api.menu.putMenuItemDoseStops(
            id: turkish,
            gid: sweetnessId,
            body: DoseStopsInput(stops: bad),
          ),
        );
        expect(drink.code, 'DOSE_STOP_INVALID');
        final branch = await refused(
          api.menu.putBranchDoseStops(
            bid: zamalek,
            gid: sweetnessId,
            body: DoseStopsInput(stops: bad),
          ),
        );
        expect(branch.code, 'DOSE_STOP_INVALID');
      }
      final thirteen = [
        for (var i = 0; i < 13; i++) DoseStop(label: 'S$i', amount: i * 0.5),
      ];
      await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: const GroupAmount(max: 10, step: 0.5, default_: 0, decimals: 1),
      );
      expect(
        (await refused(
          api.menu.putMenuItemDoseStops(
            id: turkish,
            gid: sweetnessId,
            body: DoseStopsInput(stops: thirteen),
          ),
        )).code,
        'DOSE_STOP_INVALID',
      );
      expect((await listed(sweetnessId)).amount?.stops, isEmpty);
    });

    test('a drink\'s own list wins and says so; [] names none; DELETE goes '
        'back to the organisation\'s', () async {
      await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: GroupAmount(
          max: 4,
          step: 0.5,
          default_: 0,
          decimals: 1,
          stops: const [sada, mazboot],
        ),
      );
      final own = await api.menu.putMenuItemDoseStops(
        id: turkish,
        gid: sweetnessId,
        body: const DoseStopsInput(
          stops: [DoseStop(label: 'Ziyada', amount: 2)],
        ),
      );
      expect(own.single.stopsSource, 'drink');
      expect([for (final x in own.single.stops!) x.label], ['Ziyada']);
      // The rule still carries the organisation's.
      expect(own.single.rule.stops, hasLength(2));
      final none = await api.menu.putMenuItemDoseStops(
        id: turkish,
        gid: sweetnessId,
        body: const DoseStopsInput(stops: []),
      );
      expect(
        (none.single.stopsSource, none.single.stops?.length),
        ('drink', 0),
      );
      final back = await api.menu.deleteMenuItemDoseStops(
        id: turkish,
        gid: sweetnessId,
      );
      expect(back.single.stopsSource, 'organisation');
      expect(back.single.stops, hasLength(2));
      // Not a dose of this drink: 400.
      final e = await refused(
        api.menu.putMenuItemDoseStops(
          id: latte,
          gid: sweetnessId,
          body: const DoseStopsInput(stops: []),
        ),
      );
      expect((e.status, e.code), (400, 'DOSE_GROUP_NOT_ON_ITEM'));
    });

    test('a branch\'s list: every dose group of the org, where its names '
        'come from, the drinks that keep their own', () async {
      expect(await api.menu.listBranchDoseStops(branchId: zamalek), isEmpty);
      await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: GroupAmount(
          max: 4,
          step: 0.5,
          default_: 0,
          decimals: 1,
          stops: const [mazboot],
        ),
      );
      var rows = await api.menu.listBranchDoseStops(branchId: zamalek);
      expect(
        [for (final r in rows) (r.groupName, r.stopsSource, r.drinksWithOwn)],
        [('Sweetness', 'organisation', 0)],
      );
      rows = await api.menu.putBranchDoseStops(
        bid: zamalek,
        gid: sweetnessId,
        body: const DoseStopsInput(stops: [sada, mazboot]),
      );
      expect(
        (rows.single.stopsSource, rows.single.stops.length),
        ('branch', 2),
      );
      expect(rows.single.rule.stops, hasLength(1), reason: 'the org\'s');
      // Another branch still follows the organisation.
      expect(
        (await api.menu.listBranchDoseStops(
          branchId: maadi,
        )).single.stopsSource,
        'organisation',
      );
      await api.menu.putMenuItemDoseStops(
        id: turkish,
        gid: sweetnessId,
        body: const DoseStopsInput(stops: []),
      );
      expect(
        (await api.menu.listBranchDoseStops(
          branchId: zamalek,
        )).single.drinksWithOwn,
        1,
      );
      rows = await api.menu.deleteBranchDoseStops(
        bid: zamalek,
        gid: sweetnessId,
      );
      expect(rows.single.stopsSource, 'organisation');
      // Not a dose: 400; another org's group: 404.
      final notDose = await refused(
        api.menu.putBranchDoseStops(
          bid: zamalek,
          gid: milkId,
          body: const DoseStopsInput(stops: []),
        ),
      );
      expect((notDose.status, notDose.code), (400, 'DOSE_GROUP_NOT_ON_ITEM'));
      final gone = await refused(
        api.menu.putBranchDoseStops(
          bid: zamalek,
          gid: 'not-a-group',
          body: const DoseStopsInput(stops: []),
        ),
      );
      expect(gone.status, 404);
    });

    test('the gates: a manager reads only their branch and changes '
        'nothing', () async {
      await api.menu.putModifierGroupAmount(gid: sweetnessId, body: sugar);
      s.server.persona = Persona.manager;
      expect(
        await api.menu.listBranchDoseStops(branchId: zamalek),
        hasLength(1),
      );
      expect(
        (await refused(api.menu.listBranchDoseStops(branchId: maadi))).status,
        403,
      );
      expect(
        (await refused(
          api.menu.putBranchDoseStops(
            bid: zamalek,
            gid: sweetnessId,
            body: const DoseStopsInput(stops: []),
          ),
        )).status,
        403,
      );
      expect(
        (await refused(
          api.menu.deleteMenuItemDoseStops(id: turkish, gid: sweetnessId),
        )).status,
        403,
      );
    });

    test('a new range drops the stops it no longer allows at every level; '
        'switching the dose off drops them all', () async {
      await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: GroupAmount(
          max: 4,
          step: 0.5,
          default_: 0,
          decimals: 1,
          stops: const [
            mazboot,
            DoseStop(label: 'Ziyada', amount: 2),
          ],
        ),
      );
      await api.menu.putMenuItemDoseStops(
        id: turkish,
        gid: sweetnessId,
        body: const DoseStopsInput(
          stops: [DoseStop(label: 'Lots', amount: 3.5)],
        ),
      );
      await api.menu.putBranchDoseStops(
        bid: zamalek,
        gid: sweetnessId,
        body: const DoseStopsInput(stops: [sada, mazboot]),
      );
      // Up to 1.5 tsp, sent without stops: the org's Ziyada goes, the
      // drink's only stop goes (so its list goes), the branch keeps both.
      final rule = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: const GroupAmount(max: 1.5, step: 0.5, default_: 0, decimals: 1),
      );
      expect([for (final x in rule.stops!) x.label], ['Mazboot']);
      final dose = (await api.menu.getMenuItemDoses(id: turkish)).single;
      expect(dose.stopsSource, 'organisation');
      expect(
        (await api.menu.listBranchDoseStops(branchId: zamalek)).single.stops,
        hasLength(2),
      );
      await api.menu.deleteModifierGroupAmount(gid: sweetnessId);
      expect(s.db[MenuTables.branchDoseStops].rows, isEmpty);
      expect(s.db[MenuTables.itemDoseStops].rows, isEmpty);
      expect(await api.menu.listBranchDoseStops(branchId: zamalek), isEmpty);
    });

    test('GET /dose-presets: the standard sugar levels', () async {
      final presets = await api.menu.listDosePresets();
      final p = presets.single;
      expect(p.key, 'sugar');
      expect(
        (p.rule.min, p.rule.max, p.rule.step, p.rule.default_),
        (0, 4, 0.5, 0),
      );
      expect((p.rule.decimals, p.rule.unit, p.rule.optional), (1, 'tsp', true));
      expect(p.rule.unitAr, 'معلقة');
      expect(
        [for (final x in p.rule.stops!) (x.label, x.labelAr, x.amount)],
        [
          ('Sada', 'سادة', 0),
          ('Ala el-riha', 'ع الريحة', 0.5),
          ('Mazboot', 'مظبوط', 1),
          ('Ziyada', 'زيادة', 2),
        ],
      );
    });
  });

  group('a server from before named stops (review S1)', () {
    final turkish = MenuSeedIds.item('turkish');
    // A rule stored before the feature: none of its fields.
    void storeOld(String gid) => s.db[MenuTables.groups].update(gid, {
      'effect': 'adds',
      'amount': {
        'min': 0.0,
        'max': 4.0,
        'step': 0.5,
        'default': 0.0,
        'decimals': 1,
        'unit': 'tsp',
      },
    });

    test('this server answers a stored rule with optional and stops, even one '
        'stored before them', () async {
      storeOld(sweetnessId);
      final rule = (await listed(sweetnessId)).amount!;
      expect((rule.optional, rule.stops?.length), (false, 0));
      final dose = (await api.menu.getMenuItemDoses(id: turkish)).single;
      expect((dose.stopsSource, dose.stops?.length), ('none', 0));
    });

    test('the older one: no new field on a rule or a dose, a save\'s copy of '
        'them dropped, the named-stop routes 404', () async {
      registerDoseServerBeforeStops(s.server, s.db);
      storeOld(sweetnessId);
      final listedRule = (await listed(sweetnessId)).amount!;
      expect((listedRule.optional, listedRule.stops), (null, null));
      final saved = await api.menu.putModifierGroupAmount(
        gid: sweetnessId,
        body: const GroupAmount(
          min: 0,
          max: 4,
          step: 0.5,
          default_: 0,
          decimals: 1,
          unit: 'tsp',
          unitAr: 'معلقة',
          optional: true,
          stops: [DoseStop(label: 'Sada', amount: 0)],
        ),
      );
      // serde drops what it does not know, and answers 200.
      expect(saved.toJson(), {
        'decimals': 1,
        'default': 0.0,
        'max': 4.0,
        'min': 0.0,
        'step': 0.5,
        'unit': 'tsp',
      });
      final stored = s.db[MenuTables.groups].find(sweetnessId)!['amount']!;
      expect((stored as Map).keys, isNot(contains('stops')));
      final dose = (await api.menu.getMenuItemDoses(id: turkish)).single;
      expect((dose.stops, dose.stopsSource), (null, null));
      expect(dose.rule.toJson().keys, isNot(contains('optional')));
      // Each call made only when its turn comes.
      for (final call in <Future<Object?> Function()>[
        () => api.menu.listDosePresets(),
        () => api.menu.listBranchDoseStops(branchId: SeedIds.zamalek),
        () => api.menu.putBranchDoseStops(
          bid: SeedIds.zamalek,
          gid: sweetnessId,
          body: const DoseStopsInput(stops: []),
        ),
        () => api.menu.deleteBranchDoseStops(
          bid: SeedIds.zamalek,
          gid: sweetnessId,
        ),
        () => api.menu.putMenuItemDoseStops(
          id: turkish,
          gid: sweetnessId,
          body: const DoseStopsInput(stops: []),
        ),
        () => api.menu.deleteMenuItemDoseStops(id: turkish, gid: sweetnessId),
      ]) {
        expect((await refused(call())).status, 404);
      }
    });
  });
}
