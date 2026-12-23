// The kitchen mock handlers against the backend's rules
// (`MadarRust/src/kitchen/stations.rs`).
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_admin/src/mock/kitchen_mock.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';

Future<ApiException> _refusal(Future<Object?> call) async {
  try {
    await call;
  } on ApiException catch (e) {
    return e;
  }
  fail('expected a refusal');
}

String stationId(String branch, String key) =>
    mockUuid('kitchen-station:$branch:$key');

void main() {
  late MockDb db;
  late KitchenApi api;
  setUp(() {
    final m = AdminBackend();
    db = m.db;
    api = DashboardApi(m.server).kitchen;
  });

  test('stations: by sort order then name; another branch is refused for a '
      'branch manager', () async {
    final list = await api.listStations(branchId: SeedIds.zamalek);
    expect([for (final s in list) s.name], ['Bar', 'Kitchen', 'Pastry']);
    final m = AdminBackend(persona: Persona.manager);
    final e = await _refusal(
      DashboardApi(m.server).kitchen.listStations(branchId: SeedIds.heliopolis),
    );
    expect(e.status, 403);
    final l = AdminBackend(persona: Persona.limited);
    final denied = await _refusal(
      DashboardApi(l.server).kitchen.listStations(branchId: SeedIds.maadi),
    );
    expect(denied.status, 403);
  });

  test('effective mode: the override, else KDS with an active station, '
      'else the till', () async {
    expect(kitchenEffectiveMode(db, SeedIds.zamalek), 'kds');
    expect(kitchenEffectiveMode(db, SeedIds.heliopolis), 'both');
    expect(kitchenEffectiveMode(db, SeedIds.maadi), 'till');
    expect(kitchenEffectiveMode(db, SeedIds.newCairo), 'off');
    for (final s in db[KitchenSeed.stationsTable].rows) {
      if (s['branch_id'] == SeedIds.zamalek) s['is_active'] = false;
    }
    expect(kitchenEffectiveMode(db, SeedIds.zamalek), 'till');
    final bad = await _refusal(
      api.setRoutingMode(
        body: SetRoutingModeRequest(branchId: SeedIds.zamalek, mode: 'printer'),
      ),
    );
    expect(bad.status, 400);
    final ok = await api.setRoutingMode(
      body: SetRoutingModeRequest(
        branchId: SeedIds.heliopolis,
        explicitNulls: const {'mode'},
      ),
    );
    expect(ok.mode, isNull);
    expect(ok.effective, 'kds');
  });

  test('create: a blank name is 400; a new default takes the flag', () async {
    final blank = await _refusal(
      api.createStation(
        body: CreateStationRequest(branchId: SeedIds.zamalek, name: '  '),
      ),
    );
    expect(blank.status, 400);
    final s = await api.createStation(
      body: CreateStationRequest(
        branchId: SeedIds.zamalek,
        name: ' Grill ',
        isDefault: true,
        printerBrand: PrinterBrand.star,
        printerPort: 9100,
      ),
    );
    expect(s.name, 'Grill');
    expect(s.isActive, isTrue);
    expect(s.printerBrand, PrinterBrand.star);
    final defaults = [
      for (final r in db[KitchenSeed.stationsTable].rows)
        if (r['branch_id'] == SeedIds.zamalek && r['is_default'] == true)
          r['name'],
    ];
    expect(defaults, ['Grill']);
  });

  test('update: only what is sent changes; a null clears the printer only '
      'with null_clears; a deleted station is 404', () async {
    final bar = stationId('zamalek', 'bar');
    final s = await api.updateStation(
      id: bar,
      body: const UpdateStationRequest(isActive: false),
    );
    expect(s.isActive, isFalse);
    expect(s.printerBrand, PrinterBrand.epson);
    const nulls = {'printer_brand', 'printer_ip', 'printer_port'};
    final kept = await api.updateStation(
      id: bar,
      body: const UpdateStationRequest(explicitNulls: nulls),
    );
    expect(kept.printerBrand, PrinterBrand.epson);
    final cleared = await api.updateStation(
      id: bar,
      body: const UpdateStationRequest(nullClears: true, explicitNulls: nulls),
    );
    expect(cleared.printerBrand, isNull);
    expect(cleared.printerIp, isNull);
    await api.deleteStation(id: bar);
    final gone = await _refusal(
      api.updateStation(
        id: bar,
        body: const UpdateStationRequest(name: 'x'),
      ),
    );
    expect(gone.status, 404);
  });

  test('routes: upsert by (branch, category); another branch\'s station is '
      '400; delete removes it', () async {
    await api.putCategoryRoute(
      body: CategoryRouteInput(
        branchId: SeedIds.zamalek,
        categoryId: MockSeed.categoryId('hot'),
        stationId: stationId('zamalek', 'kitchen'),
      ),
    );
    final foreign = await _refusal(
      api.putItemRoute(
        body: ItemRouteInput(
          branchId: SeedIds.zamalek,
          menuItemId: MockSeed.menuItemId('latte'),
          stationId: stationId('heliopolis', 'bar'),
        ),
      ),
    );
    expect(foreign.status, 400);
    final routes = await api.listRoutes(branchId: SeedIds.zamalek);
    expect(
      routes.categories
          .where((r) => r.categoryId == MockSeed.categoryId('hot'))
          .single
          .stationId,
      stationId('zamalek', 'kitchen'),
    );
    expect(routes.categories, hasLength(6));
    expect(routes.items, hasLength(2));
    await api.deleteCategoryRoute(
      branchId: SeedIds.zamalek,
      categoryId: MockSeed.categoryId('hot'),
    );
    final after = await api.listRoutes(branchId: SeedIds.zamalek);
    expect(after.categories, hasLength(5));
  });
}
