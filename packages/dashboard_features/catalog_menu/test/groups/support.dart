// Shared set-up for the dose backend's tests: a seeded mock server and the
// seed's choice ids.
//
// The seeded shared groups, in `sort` order: Milk (swaps milk, up to 1, six
// options), Extras (adds, any number), Coffee beans (swaps beans, exactly 1;
// Espresso, Americano, Cortado), Sweetness (nothing, exactly 1; Turkish
// coffee), Toppings (adds with per-size amounts, up to 2; Frappé, Iced
// Mocha) and Serving cup (inactive, used nowhere).
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/dashboard_catalog_menu.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';

const String groupsPath = '/menu/groups';
const String listT = '/modifier-groups';
const String groupT = '/modifier-groups/{gid}';
const String usageT = '/modifier-groups/{gid}/usage';
const String optionsT = '/modifier-groups/{gid}/options';
const String optionT = '/modifier-options/{oid}';
const String recipeT = '/modifier-options/{oid}/recipe';
const String itemsT = '/menu-items';
const String itemT = '/menu-items/{id}';
const String studioT = '/menu-items/{id}/studio';
const String attachT = '/menu-items/{id}/modifier-groups';
const String catalogT = '/inventory/orgs/{org_id}/catalog';
const String categoriesT = '/inventory/orgs/{org_id}/categories';

final String milkId = MenuSeedIds.group('milk');
final String extrasId = MenuSeedIds.group('extras');
final String beansId = MenuSeedIds.group('beans');
final String sweetnessId = MenuSeedIds.group('sweetness');
final String toppingsId = MenuSeedIds.group('toppings');
final String servingId = MenuSeedIds.group('serving');

/// The seeded shared groups in their listed order.
List<String> get seededOrder => [
  milkId,
  extrasId,
  beansId,
  sweetnessId,
  toppingsId,
  servingId,
];

/// A seeded server with the core's and the menu area's handlers, for a test
/// that changes the data or the answers before the page opens.
({MockServer server, MockDb db}) groupsServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerCatalogMenuMocks(server, db);
  return (server: server, db: db);
}
