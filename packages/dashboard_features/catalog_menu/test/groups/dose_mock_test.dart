// The dose editor's mock handlers against the backend's rules
// (MadarRust src/menu/dose.rs): the gates, what a rule must hold, the 409 for
// a swap group, state across calls, the per-size amounts a new rule drops,
// and the deducted-twice flag.
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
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
}
