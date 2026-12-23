// Shared set-up for the `combined` unit's tests: the real app shell with the
// menu area on the seeded mock server, and finders scoped to the page, its
// rows and its dialog.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_catalog_menu/dashboard_catalog_menu.dart';
import 'package:dashboard_catalog_menu/src/area_seed.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_dialog.dart';
import 'package:dashboard_catalog_menu/src/combined/combined_section.dart';
import 'package:dashboard_catalog_menu/src/mock/combined_mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const String combinedPath = '/menu/items?tab=categories';
const String listRoute = '/combined-categories';
const String oneRoute = '/combined-categories/{id}';
const String orderRoute = '/combined-categories/order';
const String hideRoute =
    '/combined-categories/{id}/hidden-branches/{branch_id}';

final String sabahOrg = SeedIds.sabahOrg;

/// The seed's combined categories.
final String drinks = combinedSeedId('drinks');
final String bites = combinedSeedId('bites');
final String morning = combinedSeedId('zamalek_morning');

/// A seeded menu category's id (`hot`, `iced`, `tea`, `juice`, `bakery`,
/// `dessert`, `breakfast`).
String cat(String key) => MenuSeedIds.category(key);

/// A seeded server with the core's and the menu area's handlers, for a test
/// that changes the data or the answers before the page opens.
({MockServer server, MockDb db}) combinedServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerCatalogMenuMocks(server, db);
  return (server: server, db: db);
}

/// Opens the page as [persona]; [branchId] scopes one branch.
Future<DashHarness> pumpCombined(
  WidgetTester tester, {
  Persona? persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
  ({MockServer server, MockDb db})? seeded,
  String? branchId,
}) async {
  final h = await DashHarness.pump(
    tester,
    areas: const [catalogMenuArea],
    path: combinedPath,
    persona: persona,
    size: size,
    locale: locale,
    dark: dark,
    server: seeded?.server,
    db: seeded?.db,
  );
  if (branchId != null) {
    await h.container.read(scopeProvider.notifier).setBranch(branchId);
    await h.settle();
  }
  return h;
}

/// The page itself.
Finder get page => find.byType(CombinedSection);

/// [f] inside the page.
Finder inPage(Finder f) => find.descendant(of: page, matching: f);

/// The row of the combined category [id].
Finder rowOf(String id) => find.byKey(CombinedSection.rowKey(id));

/// [f] inside the row of [id].
Finder inRow(String id, Finder f) =>
    find.descendant(of: rowOf(id), matching: f);

/// The dialog.
Finder get dialog => find.byType(CombinedDialog);

/// [f] inside the dialog.
Finder inDialog(Finder f) => find.descendant(of: dialog, matching: f);

/// The control a screen reader calls [label] inside [scope].
Finder labelIn(Finder scope, String label) =>
    find.descendant(of: scope, matching: find.bySemanticsLabel(label));

/// The combined categories' ids in the order [list] shows them.
List<String> shownOrder(WidgetTester tester, Key list) {
  final rows = <(double, String)>[];
  for (final e
      in find
          .descendant(
            of: find.byKey(list),
            matching: find.byWidgetPredicate((w) {
              final k = w.key;
              return k is ValueKey<String> &&
                  k.value.startsWith('combined-row-');
            }),
          )
          .evaluate()) {
    final id = (e.widget.key! as ValueKey<String>).value.substring(
      'combined-row-'.length,
    );
    rows.add((tester.getTopLeft(find.byWidget(e.widget)).dy, id));
  }
  rows.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final r in rows) r.$2];
}

/// The last recorded call to `method template`.
MockCall lastCall(DashHarness h, String method, String template) =>
    h.server.callsTo(template, method: method).last;

/// A seeded server whose `/authz/me` grants exactly [caps] to [persona]
/// (the server's own checks still follow the persona).
({MockServer server, MockDb db}) serverWithCaps(
  List<String> caps, {
  Persona persona = Persona.limited,
}) {
  final s = combinedServer(persona: persona);
  s.server.on(
    'GET',
    '/authz/me',
    (req) => MockResponse.ok({
      'user_id': persona.userId,
      'capabilities': caps,
      'everywhere': caps,
      'ask_manager': <String>[],
      'limits': <String, Object>{},
      'owner': false,
      'platform': false,
      'role_kinds': persona.roleKinds,
      'epoch': 1,
      'spec_version': 2,
    }),
  );
  return s;
}

/// Shoots the page top to bottom: `<shot>-1`, `<shot>-2`, …
Future<void> shootPage(DashHarness h, String shot) async {
  final scroll = find
      .descendant(of: page, matching: find.byType(Scrollable))
      .first;
  final position = h.tester.state<ScrollableState>(scroll).position;
  var i = 1;
  var y = 0.0;
  while (true) {
    position.jumpTo(y);
    await h.settle(rounds: 2);
    await h.shot('$shot-$i');
    if (y >= position.maxScrollExtent) break;
    y = (y + position.viewportDimension * 0.85).clamp(
      0,
      position.maxScrollExtent,
    );
    i++;
  }
}
