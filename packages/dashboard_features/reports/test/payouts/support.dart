// Shared set-up for the Pay-outs tests: the real app shell with this unit's
// page only, on the seeded mock server, and helpers that put pay-outs on the
// seed's tills.
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_reports/src/mock/payouts_mock.dart';
import 'package:dashboard_reports/src/mock/tills_report_mock.dart'
    show tillMovementsTable;
import 'package:dashboard_reports/src/payouts/payouts_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const payoutsPath = '/reports/payouts';
const payoutsTpl = '/reports/branches/{branch_id}/payouts';
const payoutRowsTpl = '/reports/branches/{branch_id}/payouts/rows';

/// This unit's page exactly as the area's `routes.dart` mounts it, with this
/// unit's mock handlers and words only.
const DashArea payoutsArea = DashArea(
  key: 'reports',
  routes: [
    DashRoute(
      path: payoutsPath,
      builder: payoutsPageBuilder,
      titleKey: 'reports.payouts.title',
      titleFallback: 'Pay-outs',
      module: OrgModule.pos,
    ),
  ],
  registerMocks: registerPayoutsMocks,
  i18nSupplements: [
    'packages/dashboard_reports/assets/i18n/en.json',
    'packages/dashboard_reports/assets/i18n/ar.json',
    'packages/dashboard_reports/assets/i18n/payouts.en.json',
    'packages/dashboard_reports/assets/i18n/payouts.ar.json',
  ],
);

/// A seeded server with the core's handlers and this unit's.
({MockServer server, MockDb db}) payoutsServer({
  Persona persona = Persona.owner,
}) {
  final db = MockDb.seeded();
  final server = MockServer(persona: persona, clock: db.clock);
  registerCoreMocks(server, db);
  registerPayoutsMocks(server, db);
  return (server: server, db: db);
}

/// Opens [path] as [persona] in the real shell.
Future<DashHarness> pumpPayouts(
  WidgetTester tester, {
  String path = payoutsPath,
  Persona? persona = Persona.owner,
  DashSize size = DashSize.desktop,
  String locale = 'en',
  bool dark = false,
  MockServer? server,
  MockDb? db,
}) => DashHarness.pump(
  tester,
  areas: const [payoutsArea],
  path: path,
  persona: persona,
  size: size,
  locale: locale,
  dark: dark,
  server: server,
  db: db,
);

/// The seed's [branch] [shift] till [daysAgo] days before the seed's today.
String seedTill(
  int daysAgo, {
  String branch = 'zamalek',
  String shift = 'morning',
}) => MockSeed.tillId(
  branch,
  MockClock.cairoDate(MockSeed.now.subtract(Duration(days: daysAgo))),
  shift,
);

/// A copy of a seed till opened [daysAgo] days back (before the seed's 30
/// days: the previous period), with no orders. Returns its id.
String addOldTill(MockDb db, int daysAgo, {String branch = 'zamalek'}) {
  final base = db['tills'].get(seedTill(1, branch: branch));
  final id = mockUuid('till:old:$branch:$daysAgo');
  final opened = MockSeed.now.subtract(Duration(days: daysAgo));
  db['tills'].insert({
    ...base,
    'id': id,
    'opened_at': opened.toUtc().toIso8601String(),
    'closed_at': opened.add(const Duration(hours: 8)).toUtc().toIso8601String(),
  }, timestamps: false);
  return id;
}

/// Records a movement on [tillId] (a pay-out unless [kind] says otherwise),
/// [minutes] after the till opened.
void addMove(
  MockDb db,
  String tillId, {
  required String id,
  required int amount,
  String kind = 'pay_out',
  String? type,
  String? itemId,
  String? itemName,
  String note = '',
  String by = 'mariam',
  String byName = 'Mariam Fathy',
  String? correctsId,
  int minutes = 60,
  bool expenseAdvance = false,
}) {
  final till = db['tills'].get(tillId);
  final at = DateTime.parse(
    '${till['opened_at']}',
  ).add(Duration(minutes: minutes));
  db[tillMovementsTable].insert({
    'id': id,
    'till_id': tillId,
    'shift_id': tillId,
    'amount': amount,
    'kind': kind,
    'note': note,
    'moved_by': SeedIds.user(by),
    'moved_by_name': byName,
    'created_at': at.toUtc().toIso8601String(),
    'corrects_id': ?correctsId,
    'payout_type': ?type,
    'payout_item_id': ?itemId,
    'payout_item_name': ?itemName,
    if (expenseAdvance) 'expense_advance_to': SeedIds.user('omar'),
  }, timestamps: false);
}

/// The milk the stock purchases name.
final String milkId = mockUuid('ingredient:full_milk');

/// The period's pay-outs (Zamalek, the last few days) and the previous
/// period's (a till 40 days back):
///
/// | this period                    | EGP   | previous       | EGP |
/// |--------------------------------|-------|----------------|-----|
/// | Expense "Cleaning"             | 100   | Expense        | 50  |
/// | Expense "Wrong" (corrected)    | (20)  | Unspecified    | 60  |
/// | Stock purchase, milk (Karim)   | 50    |                |     |
/// | Stock purchase, no item        | 25    |                |     |
/// | Unspecified "Old till" (Karim) | 30    |                |     |
/// | Owner withdrawal               | 200   |                |     |
///
/// plus a pay-in (+40), a safe drop (−300) and the correction (+20).
void seedPayouts(MockDb db) {
  final t1 = seedTill(1);
  final t2 = seedTill(2);
  final t3 = seedTill(3, branch: 'maadi', shift: 'evening');
  addMove(
    db,
    t1,
    id: 'po-clean',
    amount: -10000,
    type: 'expense',
    note: 'Cleaning supplies',
    minutes: 30,
  );
  addMove(
    db,
    t1,
    id: 'po-wrong',
    amount: -2000,
    type: 'expense',
    note: 'Wrong amount',
    minutes: 40,
  );
  addMove(
    db,
    t1,
    id: 'po-wrong-fix',
    amount: 2000,
    kind: 'correction',
    correctsId: 'po-wrong',
    note: 'Reversed',
    minutes: 45,
  );
  addMove(
    db,
    t1,
    id: 'pi-change',
    amount: 4000,
    kind: 'pay_in',
    note: 'Change',
    minutes: 50,
  );
  addMove(
    db,
    t2,
    id: 'po-milk',
    amount: -5000,
    type: 'stock_purchase',
    itemId: milkId,
    itemName: 'Full cream milk',
    note: 'Milk run',
    by: 'karim',
    byName: 'Karim Adel',
    minutes: 20,
  );
  addMove(
    db,
    t2,
    id: 'po-bread',
    amount: -2500,
    type: 'stock_purchase',
    note: 'Bread',
    minutes: 25,
  );
  addMove(
    db,
    t2,
    id: 'po-old',
    amount: -3000,
    note: 'Old till pay-out',
    by: 'karim',
    byName: 'Karim Adel',
    minutes: 35,
  );
  addMove(
    db,
    t2,
    id: 'sd-1',
    amount: -30000,
    kind: 'safe_drop',
    note: 'Safe',
    minutes: 90,
  );
  addMove(
    db,
    t3,
    id: 'po-owner',
    amount: -20000,
    type: 'owner_withdrawal',
    note: 'Owner took cash',
    by: 'omar',
    byName: 'Omar Fathy',
    minutes: 15,
    expenseAdvance: false,
  );
  final old = addOldTill(db, 40);
  addMove(
    db,
    old,
    id: 'po-prev-exp',
    amount: -5000,
    type: 'expense',
    note: 'Last month',
  );
  addMove(db, old, id: 'po-prev-none', amount: -6000, note: 'Last month');
}

Finder get payoutsPage => find.byType(PayoutsPage);

/// [f] inside the page.
Finder inPage(Finder f) => find.descendant(of: payoutsPage, matching: f);

/// The text [s] inside the page.
Finder pageText(String s) => inPage(find.text(s));

/// [f] inside the widget keyed [key].
Finder inKey(String key, Finder f) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: f);

/// Every text under the widget keyed [key], joined.
String textsIn(WidgetTester tester, String key) => [
  for (final e
      in find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(RichText),
          )
          .evaluate())
    (e.widget as RichText).text.toPlainText(),
].join(' | ');

/// The header's export button.
Finder get exportButton => inPage(find.byType(DashExportButton));

/// Picks [option] in the filter select keyed [key].
Future<void> pickFilter(DashHarness h, String key, String option) async {
  await h.tap(inKey(key, find.byType(DashSelectTrigger)));
  final list = find.byWidgetPredicate((w) => w is DashOptionList);
  await h.tap(find.descendant(of: list, matching: find.text(option)).last);
}

/// "EGP 1,234.50" for [piastres], as the page writes it in English.
String egp(int piastres) => const DashFormat().fmtMoney(piastres);
