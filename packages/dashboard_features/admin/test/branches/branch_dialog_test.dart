// The branch dialog (ADM-BRA-020..038): its fields, what Save and Create
// send, the warehouse Type, the refusals and the re-seed from a refresh.
import 'package:dashboard_admin/src/branches/branch_dialog.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

Finder _inDialog(Finder f) =>
    find.descendant(of: find.byType(BranchDialog), matching: f);

Finder _dialogText(String s) => _inDialog(find.text(s));

const _offHint = 'Each sale is credited to whoever is signed in on the till.';
const _chargeHint = "The till asks who's serving before it takes the payment.";
const _handoverHint =
    'The till takes the payment first and asks who served each order when it '
    'is handed over. Online orders are still asked at Charge, and branches '
    'with the order flow off ask at Charge.';
const _flowOff = 'The order flow is off here, so tills ask at Charge.';
const _dawam = 'People clocked in on Dawam come first.';

/// What a paid plan has (`madar_plan::Feature`), and a Free one.
const _paid = {
  'inventory',
  'loyalty',
  'online',
  'bookings',
  'floor',
  'kitchen',
  'dawam',
  'branding',
  'basira',
};
const _free = {'floor'};

/// The "Who's serving?" select.
DashSelectField<String> _servePick(WidgetTester tester) =>
    tester.widget<DashSelectField<String>>(field('branch-serve-pick'));

/// Its hint, as the field gives it.
String? _hint(WidgetTester tester) => _servePick(tester).description;

/// What the select shows: the label of its chosen option.
String _shown(WidgetTester tester) {
  final f = _servePick(tester);
  return f.options.firstWhere((o) => o.value == f.value).label;
}

/// Picks [label] in the "Who's serving?" select (its box, not the field's
/// centre: a long hint under it would take the tap).
Future<void> _choose(DashHarness h, String label) async {
  await h.tap(
    find.descendant(
      of: field('branch-serve-pick'),
      matching: find.byType(DashSelect<String>),
    ),
  );
  await pick(h, label);
}

/// The amber line under it (At handover with the order flow off).
Finder get _flowOffLine =>
    find.byKey(const ValueKey('branch-serve-pick-flow-off'));

/// Sets the business's rule ([v] a `ServePick` value).
void _orgRule(MockDb db, String v) =>
    db['orgs'].get(SeedIds.sabahOrg)['serve_pick'] = v;

/// Puts the organisation on [features] (what the core's entitlements say).
Future<void> _plan(DashHarness h, Set<String> features) async {
  h.container.read(planFeaturesProvider.notifier).set(features);
  await h.settle();
}

Finder _switch(String label) =>
    find.byWidgetPredicate((w) => w is DashSwitch && w.semanticLabel == label);

Future<void> _type(DashHarness h, String key, String text) =>
    h.enterText(field(key), text);

Future<void> _submit(DashHarness h) =>
    h.tapKey(const ValueKey('branch-submit'));

Future<void> _kind(DashHarness h, String label) => h.tap(
  find.descendant(of: field('branch-kind'), matching: find.text(label)),
);

Future<void> _printer(DashHarness h, String label) async {
  await h.tap(field('branch-printer-model'));
  await pick(h, label);
}

Map<String, Object?> _patch(DashHarness h) => lastBody(h.server, itemRoute);

Map<String, Object?> _post(DashHarness h) =>
    lastBody(h.server, listRoute, method: 'POST');

List<MockCall> _posts(DashHarness h) =>
    h.server.callsTo(listRoute, method: 'POST');

List<MockCall> _patches(DashHarness h) =>
    h.server.callsTo(itemRoute, method: 'PATCH');

Future<DashHarness> _edit(
  WidgetTester tester,
  String id, {
  Persona persona = Persona.owner,
  ({MockServer server, MockDb db})? s,
}) => pumpBranches(
  tester,
  path: '$branchesPath?edit=$id',
  persona: persona,
  server: s?.server,
  db: s?.db,
);

/// A platform admin with Sabah picked, on [path].
Future<DashHarness> _asPlatform(
  WidgetTester tester,
  String path, {
  ({MockServer server, MockDb db})? s,
}) async {
  final h = await pumpBranches(
    tester,
    persona: Persona.platform,
    server: s?.server,
    db: s?.db,
  );
  await h.container.read(selectedOrgProvider.notifier).select(SeedIds.sabahOrg);
  await h.settle();
  await h.go(path);
  return h;
}

void main() {
  testWidgets('ADM-BRA-020 the titles: New Branch, Edit Branch, and the '
      'warehouse ones following the Type live; the description', (
    tester,
  ) async {
    final h = await pumpBranches(tester, path: '$branchesPath?edit=new');
    expect(_dialogText('New Branch'), findsOneWidget);
    expect(
      _dialogText('Manage your branch locations and printer config'),
      findsOneWidget,
    );
    await _kind(h, 'Warehouse');
    expect(_dialogText('New warehouse'), findsOneWidget);
    await h.tapText('Cancel');
    await h.go('$branchesPath?edit=${SeedIds.zamalek}');
    expect(_dialogText('Edit Branch'), findsOneWidget);
    await _kind(h, 'Warehouse');
    expect(_dialogText('Edit warehouse'), findsOneWidget);
  });

  testWidgets('ADM-BRA-020 phone: a centred card, its field pairs in one '
      'column', (tester) async {
    await pumpBranches(
      tester,
      path: '$branchesPath?edit=${SeedIds.zamalek}',
      size: DashSize.phone,
    );
    expectPhoneDialog(tester, primary: 'Save', secondary: 'Cancel');
    expect(
      tester.getTopLeft(field('branch-timezone')).dy,
      greaterThan(tester.getTopLeft(field('branch-phone')).dy),
    );
  });

  testWidgets('ADM-BRA-021 the name is required; "Warehouse name" for a '
      'warehouse', (tester) async {
    final h = await pumpBranches(tester, path: '$branchesPath?edit=new');
    expect(_dialogText('Branch Name'), findsOneWidget);
    await _submit(h);
    expect(_dialogText('This field is required'), findsOneWidget);
    expect(_posts(h), isEmpty);
    await _kind(h, 'Warehouse');
    expect(_dialogText('Warehouse name'), findsOneWidget);
  });

  testWidgets('ADM-BRA-022/026/023/029 a new branch: blank phone and address '
      'are null, Africa/Cairo, radius 200, the timezone list', (tester) async {
    final h = await pumpBranches(tester, path: '$branchesPath?edit=new');
    expect(h.server.callsTo(timezonesRoute), hasLength(1));
    expect(_dialogText('Africa/Cairo'), findsOneWidget);
    expect(
      _dialogText(
        'Optional. Used to auto-resolve which branch a device '
        'is at.',
      ),
      findsOneWidget,
    );
    expect(fieldText(tester, 'branch-radius'), '200');
    await _type(h, 'branch-name', 'Sheikh Zayed');
    await _type(h, 'branch-latitude', '30.0444');
    await _type(h, 'branch-longitude', '31.2357');
    await _submit(h);
    await h.expectToast('Branch created');
    final body = _post(h);
    expect(body['org_id'], SeedIds.sabahOrg);
    expect(body['kind'], 'branch');
    expect(body.containsKey('phone') && body['phone'] == null, isTrue);
    expect(body.containsKey('address') && body['address'] == null, isTrue);
    expect(body['timezone'], 'Africa/Cairo');
    expect(body['latitude'], 30.0444);
    expect(body['longitude'], 31.2357);
    expect(body['geo_radius_meters'], 200);
  });

  testWidgets('ADM-BRA-022/026 (divergence) emptying a stored phone or '
      'address clears it', (tester) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await _type(h, 'branch-phone', '');
    await _type(h, 'branch-address', '');
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patch(h)['phone'], '');
    expect(_patch(h)['address'], '');
    expect(branchRow(s.db, SeedIds.zamalek)['address'], '');
  });

  testWidgets('ADM-BRA-023 another timezone from the searchable list', (
    tester,
  ) async {
    final h = await _edit(tester, SeedIds.zamalek);
    await h.tap(_dialogText('Africa/Cairo'));
    await h.enterText(find.byType(DashOptionList<String>), 'riyadh');
    await h.tapText('Asia/Riyadh');
    await _submit(h);
    expect(_patch(h)['timezone'], 'Asia/Riyadh');
    await h.flushTimers();
  });

  // FDASH-U7 (both halves): the server says whether a branch follows the
  // business's zone (`timezone_own: null`) and takes an explicit null to go
  // back to it. "Same as the business (<zone>)" is the first choice.
  testWidgets('ADM-BRA-023 a branch that follows the business shows it, and '
      'saving leaves it following', (tester) async {
    final s = branchesServer();
    branchRow(s.db, SeedIds.zamalek)['timezone'] = null;
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    expect(_dialogText('Same as the business (Africa/Cairo)'), findsOneWidget);
    await _submit(h);
    expect(_patch(h).containsKey('timezone'), isFalse);
    expect(branchRow(s.db, SeedIds.zamalek)['timezone'], isNull);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-023 a branch with its own zone can go back to the '
      "business's: an explicit null", (tester) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await h.tap(_dialogText('Africa/Cairo'));
    await h.tapText('Same as the business (Africa/Cairo)');
    await _submit(h);
    final body = _patch(h);
    expect(body.containsKey('timezone'), isTrue);
    expect(body['timezone'], isNull);
    expect(branchRow(s.db, SeedIds.zamalek)['timezone'], isNull);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-023 a following branch given a zone of its own sends '
      'that zone', (tester) async {
    final s = branchesServer();
    branchRow(s.db, SeedIds.zamalek)['timezone'] = null;
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await h.tap(_dialogText('Same as the business (Africa/Cairo)'));
    await h.enterText(find.byType(DashOptionList<String>), 'riyadh');
    await h.tapText('Asia/Riyadh');
    await _submit(h);
    expect(_patch(h)['timezone'], 'Asia/Riyadh');
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-024 old bills: a whole number 1..168, default 3', (
    tester,
  ) async {
    final h = await _edit(tester, SeedIds.zamalek);
    expect(fieldText(tester, 'branch-old-bill-hours'), '3');
    await _type(h, 'branch-old-bill-hours', '200');
    await _submit(h);
    expect(_inDialog(find.textContaining('168')), findsWidgets);
    expect(_patches(h), isEmpty);
    await _type(h, 'branch-old-bill-hours', '12');
    await _submit(h);
    expect(_patch(h)['old_bill_hours'], 12);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-024 Enter in a number box submits, as in the web form', (
    tester,
  ) async {
    final h = await _edit(tester, SeedIds.zamalek);
    await _type(h, 'branch-old-bill-hours', '12');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await h.settle();
    expect(_patch(h)['old_bill_hours'], 12);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-025 the drawer float in pounds, sent in piastres; '
      'blank is null', (tester) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    final stored = branchRow(s.db, SeedIds.zamalek)['standard_float']! as num;
    final shown = fieldText(tester, 'branch-standard-float');
    expect(double.parse(shown.replaceAll(',', '')), stored / 100);
    await _type(h, 'branch-standard-float', '1500.5');
    await _submit(h);
    expect(_patch(h)['standard_float'], 150050);
    await h.flushTimers();
    await h.go('$branchesPath?edit=${SeedIds.maadi}');
    await _type(h, 'branch-standard-float', '');
    await _submit(h);
    final body = _patch(h);
    expect(body.containsKey('standard_float'), isTrue);
    expect(body['standard_float'], isNull);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-027/028 the printer: a model shows IP and Port; None '
      'sends brand, IP and port as null', (tester) async {
    final h = await pumpBranches(tester, path: '$branchesPath?edit=new');
    expect(_dialogText('Printer Configuration'), findsOneWidget);
    expect(_dialogText('None (no printer)'), findsOneWidget);
    expect(field('branch-printer-ip'), findsNothing);
    await _printer(h, 'Star TSP100');
    expect(fieldText(tester, 'branch-printer-port'), '9100');
    await _type(h, 'branch-printer-ip', '192.168.1.120');
    await _type(h, 'branch-name', 'Sheikh Zayed');
    await _submit(h);
    await h.expectToast('Branch created');
    expect(_post(h)['printer_brand'], 'star');
    expect(_post(h)['printer_ip'], '192.168.1.120');
    expect(_post(h)['printer_port'], 9100);

    await h.go('$branchesPath?edit=${SeedIds.zamalek}');
    await _printer(h, 'None (no printer)');
    expect(field('branch-printer-ip'), findsNothing);
    await _submit(h);
    final body = _patch(h);
    for (final k in ['printer_brand', 'printer_ip', 'printer_port']) {
      expect(body.containsKey(k), isTrue, reason: k);
      expect(body[k], isNull, reason: k);
    }
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-030/031 a platform admin: the override switch, on '
      'sends percent as fractions', (tester) async {
    final h = await _asPlatform(
      tester,
      '$branchesPath?edit=${SeedIds.zamalek}',
    );
    expect(_dialogText('This branch taxes differently'), findsOneWidget);
    // Every seed branch carries its own rates: the switch is on.
    expect(
      tester.widget<DashSwitch>(_switch('This branch taxes differently')).value,
      isTrue,
    );
    await _type(h, 'branch-tax-rate', '5');
    await _type(h, 'branch-service-charge', '12');
    await h.tap(_switch('Menu prices include tax'));
    await _submit(h);
    final body = _patch(h);
    expect(body['tax_rate'], closeTo(0.05, 1e-9));
    expect(body['service_charge_rate'], closeTo(0.12, 1e-9));
    expect(body['tax_inclusive'], isFalse);
    expect(body['service_charge_taxable'], isTrue);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-031 the override off: all four sent as null', (
    tester,
  ) async {
    final h = await _asPlatform(
      tester,
      '$branchesPath?edit=${SeedIds.zamalek}',
    );
    await h.tap(_switch('This branch taxes differently'));
    expect(field('branch-tax-rate'), findsNothing);
    await _submit(h);
    final body = _patch(h);
    for (final k in [
      'tax_rate',
      'tax_inclusive',
      'service_charge_rate',
      'service_charge_taxable',
    ]) {
      expect(body.containsKey(k), isTrue, reason: k);
      expect(body[k], isNull, reason: k);
    }
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-034 (divergence) a platform admin\'s override on a new '
      'branch rides the follow-up PATCH (the POST takes no rates)', (
    tester,
  ) async {
    final h = await _asPlatform(tester, '$branchesPath?edit=new');
    await _type(h, 'branch-name', 'Sheikh Zayed');
    await h.tap(_switch('This branch taxes differently'));
    await _type(h, 'branch-tax-rate', '5');
    await _submit(h);
    await h.expectToast('Branch created');
    expect(_post(h).containsKey('tax_rate'), isFalse);
    expect(_patch(h)['tax_rate'], closeTo(0.05, 1e-9));
    expect(_patch(h)['old_bill_hours'], 3);
  });

  // WEB-U9 (Flutter twin): the override is per field on the server
  // (COALESCE(branch, org) each). A branch with only its tax rate set was
  // saved with the dialog's defaults for the rest (exclusive, no service
  // charge), flipping an inclusive business's branch.
  testWidgets('ADM-BRA-031 a partly-set override shows the business\'s '
      'figures for the rest, and saving keeps them', (tester) async {
    final s = branchesServer();
    branchRow(s.db, SeedIds.zamalek)
      ..['tax_rate'] = 0.05
      ..['tax_inclusive'] = null
      ..['service_charge_rate'] = null
      ..['service_charge_taxable'] = null;
    s.db['orgs'].get(SeedIds.sabahOrg)
      ..['tax_rate'] = 0.14
      ..['tax_inclusive'] = true
      ..['service_charge_rate'] = 0.12
      ..['service_charge_taxable'] = false;
    final h = await _asPlatform(
      tester,
      '$branchesPath?edit=${SeedIds.zamalek}',
      s: s,
    );
    expect(
      tester.widget<DashSwitch>(_switch('Menu prices include tax')).value,
      isTrue,
    );
    await _submit(h);
    final body = _patch(h);
    expect(body['tax_rate'], closeTo(0.05, 1e-9));
    expect(body['tax_inclusive'], isTrue);
    expect(body['service_charge_rate'], closeTo(0.12, 1e-9));
    expect(body['service_charge_taxable'], isFalse);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-030/031 an owner never sees the override; the stored '
      'rates go back unchanged', (tester) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    expect(_dialogText('This branch taxes differently'), findsNothing);
    await _submit(h);
    final row = branchRow(s.db, SeedIds.zamalek);
    final body = _patch(h);
    expect(body['tax_rate'], row['tax_rate']);
    expect(body['tax_inclusive'], row['tax_inclusive']);
    expect(body['service_charge_rate'], row['service_charge_rate']);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-030 a warehouse never shows the override, even to a '
      'platform admin', (tester) async {
    final h = await _asPlatform(tester, '$branchesPath?edit=new-warehouse');
    expect(_dialogText('This branch taxes differently'), findsNothing);
    await _kind(h, 'Branch');
    expect(_dialogText('This branch taxes differently'), findsOneWidget);
  });

  testWidgets('ADM-BRA-032/033 Active (edit only) and Save: one PATCH, '
      '"Branch updated", the list asked again, closed', (tester) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    expect(
      _dialogText('Inactive branches are hidden from the POS.'),
      findsOneWidget,
    );
    await _type(h, 'branch-name', 'Zamalek Riverside');
    await h.tap(_switch('Active'));
    final lists = h.server.callsTo(listRoute, method: 'GET').length;
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patches(h), hasLength(1));
    final body = _patch(h);
    expect(body['name'], 'Zamalek Riverside');
    expect(body['is_active'], isFalse);
    expect(body.containsKey('kind'), isFalse, reason: 'Type unchanged');
    // FDASH-U7: the zone is the EFFECTIVE one (the business's for a branch
    // that follows it); sent back untouched it pinned it on the branch.
    expect(body.containsKey('timezone'), isFalse, reason: 'zone untouched');
    for (final k in [
      'address',
      'phone',
      'printer_brand',
      'latitude',
      'geo_radius_meters',
      'old_bill_hours',
      'standard_float',
    ]) {
      expect(body.containsKey(k), isTrue, reason: k);
    }
    expect(find.byType(BranchDialog), findsNothing);
    expect(
      h.server.callsTo(listRoute, method: 'GET').length,
      greaterThan(lists),
    );
    expect(rowOf('Zamalek Riverside'), findsOneWidget);
    expect(branchRow(s.db, SeedIds.zamalek)['is_active'], isFalse);

    await h.go('$branchesPath?edit=new');
    expect(_switch('Active'), findsNothing);
  });

  testWidgets('ADM-BRA-033/038 a branch made a warehouse: kind sent, '
      'stored', (tester) async {
    final s = branchesServer();
    final row = addLocation(s.db, name: 'Abbasiya Kiosk', kind: 'branch');
    final h = await _edit(tester, row['id']! as String, s: s);
    await _kind(h, 'Warehouse');
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patch(h)['kind'], 'warehouse');
    expect(branchRow(s.db, row['id']! as String)['kind'], 'warehouse');
    final pill = find.descendant(
      of: rowOf('Abbasiya Kiosk'),
      matching: find.byType(DashStatusPill),
    );
    expect(tester.widget<DashStatusPill>(pill.first).label, 'Warehouse');
  });

  testWidgets('ADM-BRA-033 a branch still selling: BRANCH_STILL_SELLING, '
      'the dialog stays', (tester) async {
    final h = await _edit(tester, SeedIds.zamalek);
    await _kind(h, 'Warehouse');
    await _submit(h);
    await h.expectToast(h.t('errors.codes.BRANCH_STILL_SELLING'));
    expect(_dialogText('Edit warehouse'), findsOneWidget);
  });

  testWidgets('ADM-BRA-033/034 over max_warehouses: WAREHOUSE_LIMIT on a '
      'switch and on a create', (tester) async {
    final s = branchesServer();
    addLocation(s.db);
    final kiosk = addLocation(s.db, name: 'Abbasiya Kiosk', kind: 'branch');
    maxWarehouses(s.db, 1);
    final h = await _edit(tester, kiosk['id']! as String, s: s);
    await _kind(h, 'Warehouse');
    await _submit(h);
    await h.expectToast(h.t('errors.codes.WAREHOUSE_LIMIT'));
    await h.tapText('Cancel');
    await h.go('$branchesPath?edit=new-warehouse');
    await _type(h, 'branch-name', 'Badr Warehouse');
    await _submit(h);
    await h.expectToast(h.t('errors.codes.WAREHOUSE_LIMIT'));
    expect(_dialogText('New warehouse'), findsOneWidget);
  });

  testWidgets('ADM-BRA-034 create: POST without till settings, then PATCH '
      'them onto the new branch', (tester) async {
    final h = await pumpBranches(tester, path: '$branchesPath?edit=new');
    await _type(h, 'branch-name', 'Sheikh Zayed');
    await _type(h, 'branch-old-bill-hours', '6');
    await _type(h, 'branch-standard-float', '2000');
    await _submit(h);
    await h.expectToast('Branch created');
    final post = _post(h);
    expect(post.containsKey('old_bill_hours'), isFalse);
    expect(post.containsKey('standard_float'), isFalse);
    final made = branchNamed(h.db!, 'Sheikh Zayed');
    expect(_patches(h).single.path, '/branches/${made['id']}');
    expect(_patch(h)['old_bill_hours'], 6);
    expect(_patch(h)['standard_float'], 200000);
    expect(rowOf('Sheikh Zayed'), findsOneWidget);
    expect(find.byType(BranchDialog), findsNothing);
  });

  testWidgets('ADM-BRA-034/038 a warehouse: one POST with kind, no till '
      'settings, no printer box, "Warehouse created"', (tester) async {
    final h = await pumpBranches(
      tester,
      path: '$branchesPath?edit=new-warehouse',
    );
    expect(field('branch-old-bill-hours'), findsNothing);
    expect(field('branch-standard-float'), findsNothing);
    expect(_dialogText('Printer Configuration'), findsNothing);
    await _type(h, 'branch-name', 'Badr Warehouse');
    await _submit(h);
    await h.expectToast('Warehouse created');
    expect(_post(h)['kind'], 'warehouse');
    expect(_patches(h), isEmpty);
    expect(stat(tester, 'Warehouses').value, 1);
  });

  testWidgets('ADM-BRA-035 while saving: the spinner, Cancel off; a failure '
      'toasts and the dialog stays', (tester) async {
    final s = branchesServer();
    final gate = s.server.hold('PATCH', itemRoute);
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await _submit(h);
    DashButton btn(String label) => tester.widget(
      _inDialog(
        find.byWidgetPredicate((w) => w is DashButton && w.label == label),
      ),
    );
    expect(btn('Save').loading, isTrue);
    expect(btn('Cancel').onPressed, isNull);
    gate.release();
    await h.settle();
    await h.expectToast('Branch updated');

    final boom = MockResponse.error(500, 'boom');
    s.server.fail('PATCH', itemRoute, boom);
    await h.go('$branchesPath?edit=${SeedIds.maadi}');
    await _submit(h);
    await h.expectToast(h.refusalWords(boom));
    expect(_dialogText('Edit Branch'), findsOneWidget);
    expect(btn('Cancel').onPressed, isNotNull);
  });

  testWidgets('ADM-BRA-036 (divergence) the till-settings PATCH fails after '
      'the POST: Create again retries the PATCH, no second branch', (
    tester,
  ) async {
    final s = branchesServer();
    final boom = MockResponse.error(500, 'boom');
    s.server.fail('PATCH', itemRoute, boom);
    final h = await pumpBranches(
      tester,
      path: '$branchesPath?edit=new',
      server: s.server,
      db: s.db,
    );
    await _type(h, 'branch-name', 'Sheikh Zayed');
    await _submit(h);
    await h.expectToast(h.refusalWords(boom));
    expect(_posts(h), hasLength(1));
    expect(rowOf('Sheikh Zayed'), findsOneWidget, reason: 'it exists');
    await _submit(h);
    await h.expectToast('Branch created');
    expect(_posts(h), hasLength(1));
    expect(_patches(h), hasLength(2));
    expect(_patches(h).first.path, _patches(h).last.path);
    expect(
      s.db['branches'].where((r) => r['name'] == 'Sheikh Zayed'),
      hasLength(1),
    );
  });

  testWidgets('ADM-BRA-037 (divergence) a cleared number box is null, not 0; '
      'the radius is required', (tester) async {
    final h = await _edit(tester, SeedIds.zamalek);
    await _type(h, 'branch-radius', '');
    await _type(h, 'branch-printer-port', '');
    await _submit(h);
    // A blank radius would send null, which the server keeps as the old one.
    expect(_patches(h), isEmpty);
    await _type(h, 'branch-radius', '150');
    await _submit(h);
    final body = _patch(h);
    expect(body['printer_port'], isNull);
    expect(body['geo_radius_meters'], 150);
    await h.flushTimers();
  });

  testWidgets('ADM-BRA-019/020 an edit whose branch leaves the list (deleted '
      'elsewhere) closes', (tester) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    expect(find.byType(BranchDialog), findsOneWidget);
    s.db['branches'].removeWhere((r) => r['id'] == SeedIds.zamalek);
    h.container.read(realtimeBusProvider).invalidate(const ['/branches']);
    await h.settle();
    expect(find.byType(BranchDialog), findsNothing);
    expect(h.location.path, branchesPath);
    expect(h.location.queryParameters['edit'], isNull);
  });

  testWidgets('ADM-BRA-038 the Type: Branch / Warehouse, its hint, and the '
      'amber line when an edit changes it', (tester) async {
    final h = await _edit(tester, SeedIds.zamalek);
    expect(_dialogText('Type'), findsOneWidget);
    expect(
      _dialogText('Sells through tills and devices, and keeps its own stock.'),
      findsOneWidget,
    );
    expect(
      _inDialog(find.textContaining('It must have no open tills')),
      findsNothing,
    );
    await _kind(h, 'Warehouse');
    expect(
      _dialogText(
        'Holds stock and sends it to branches. It never sells: no '
        'tills, devices or menu.',
      ),
      findsOneWidget,
    );
    expect(
      _dialogText(
        'It must have no open tills, open orders or bills, and no '
        'paired devices. Its menu settings are kept for if you switch it '
        'back.',
      ),
      findsOneWidget,
    );
    expect(field('branch-old-bill-hours'), findsNothing);
    expect(_dialogText('Printer Configuration'), findsNothing);
    await _kind(h, 'Branch');
    expect(
      _inDialog(find.textContaining('It must have no open tills')),
      findsNothing,
    );
    expect(field('branch-old-bill-hours'), findsOneWidget);
  });

  testWidgets('ADM-BRA-038 a warehouse made a branch: the "Its stock stays" '
      'line, kind sent', (tester) async {
    final s = branchesServer();
    final w = addLocation(s.db);
    final h = await _edit(tester, w['id']! as String, s: s);
    expect(_dialogText('Edit warehouse'), findsOneWidget);
    await _kind(h, 'Branch');
    expect(
      _dialogText(
        'Its stock stays. Set up its menu, tills and devices to '
        'start selling.',
      ),
      findsOneWidget,
    );
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patch(h)['kind'], 'branch');
  });

  testWidgets('serve pick: a branch that follows the business reads "Same '
      'as the business (Off)" with that rule\'s line; a rule chosen is sent '
      'and stored; "Same as the business" again sends an explicit null; '
      'pick_teller_at_checkout is never sent', (tester) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    expect(_dialogText("Who's serving?"), findsOneWidget);
    expect(_servePick(tester).value, 'inherit');
    expect(_shown(tester), 'Same as the business (Off)');
    expect(_hint(tester), _offHint);
    await _choose(h, 'At Charge');
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patch(h)['serve_pick'], 'at_charge');
    expect(_patch(h).containsKey('pick_teller_at_checkout'), isFalse);
    expect(branchRow(s.db, SeedIds.zamalek)['serve_pick'], 'at_charge');

    await h.go('$branchesPath?edit=${SeedIds.zamalek}');
    expect(_shown(tester), 'At Charge');
    await _choose(h, 'Same as the business (Off)');
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patch(h).containsKey('serve_pick'), isTrue);
    expect(_patch(h)['serve_pick'], isNull, reason: 'back to the business');
    expect(branchRow(s.db, SeedIds.zamalek)['serve_pick'], isNull);
  });

  testWidgets(
    'serve pick: each rule of the branch\'s own loads with its line',
    (tester) async {
      final s = branchesServer();
      branchRow(s.db, SeedIds.maadi)
        ..['serve_pick'] = 'at_handover'
        ..['order_flow_enabled'] = true;
      branchRow(s.db, SeedIds.zamalek)['serve_pick'] = 'off';
      final h = await _edit(tester, SeedIds.maadi, s: s);
      await _plan(h, _free);
      expect(_shown(tester), 'At handover');
      expect(_hint(tester), _handoverHint);
      expect(_flowOffLine, findsNothing, reason: 'the order flow is on');
      await h.tap(_inDialog(find.text('Cancel')));
      await h.go('$branchesPath?edit=${SeedIds.zamalek}');
      expect(_shown(tester), 'Off');
      expect(_hint(tester), _offHint);
    },
  );

  testWidgets('serve pick: At handover with the order flow off says tills ask '
      'at Charge, until the flow is switched on', (tester) async {
    const flow = 'Track orders until they are handed over';
    final h = await _edit(tester, SeedIds.zamalek);
    expect(_flowOffLine, findsNothing);
    await _choose(h, 'At handover');
    expect(_flowOffLine, findsOneWidget);
    expect(_dialogText(_flowOff), findsOneWidget);
    await _choose(h, 'At Charge');
    expect(_flowOffLine, findsNothing);
    await _choose(h, 'At handover');
    expect(_flowOffLine, findsOneWidget);
    await h.tap(_switch(flow));
    expect(_flowOffLine, findsNothing);
  });

  testWidgets('serve pick: a business at At handover names it, and warns on a '
      'branch that follows it with the order flow off', (tester) async {
    final s = branchesServer();
    _orgRule(s.db, 'at_handover');
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await _plan(h, _free);
    expect(_shown(tester), 'Same as the business (At handover)');
    expect(_hint(tester), _handoverHint);
    expect(_flowOffLine, findsOneWidget);
  });

  testWidgets('order flow: off by default with its QR and threshold hidden; '
      'Save sends the switch, the QR and null minutes (the default); typed '
      'minutes are sent', (tester) async {
    const flow = 'Track orders until they are handed over';
    const qr = 'Print a tracking QR on the receipt';
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    expect(tester.widget<DashSwitch>(_switch(flow)).value, isFalse);
    expect(_dialogText(qr), findsNothing);
    expect(find.byKey(const ValueKey('branch-order-flow-late')), findsNothing);

    await h.tap(_switch(flow));
    expect(tester.widget<DashSwitch>(_switch(qr)).value, isFalse);
    expect(
      find.byKey(const ValueKey('branch-order-flow-late')),
      findsOneWidget,
    );
    await h.tap(_switch(qr));
    await _submit(h);
    await h.expectToast('Branch updated');
    final sent = _patch(h);
    expect(sent['order_flow_enabled'], isTrue);
    expect(sent['order_flow_receipt_qr'], isTrue);
    expect(sent.containsKey('order_flow_late_minutes'), isTrue);
    expect(sent['order_flow_late_minutes'], isNull, reason: 'blank = default');
    final row = branchRow(s.db, SeedIds.zamalek);
    expect(row['order_flow_enabled'], isTrue);
    expect(row['order_flow_receipt_qr'], isTrue);

    // It loads what was stored, and sends the minutes typed.
    row['order_flow_late_minutes'] = 7;
    await h.go('$branchesPath?edit=${SeedIds.zamalek}');
    expect(tester.widget<DashSwitch>(_switch(flow)).value, isTrue);
    expect(tester.widget<DashSwitch>(_switch(qr)).value, isTrue);
    await _type(h, 'branch-order-flow-late', '12');
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patch(h)['order_flow_late_minutes'], 12);
  });

  testWidgets('serve pick: in Arabic, with the till\'s words', (tester) async {
    final s = branchesServer();
    _orgRule(s.db, 'at_charge');
    await pumpBranches(
      tester,
      path: '$branchesPath?edit=${SeedIds.zamalek}',
      locale: 'ar',
      server: s.server,
      db: s.db,
    );
    expect(_dialogText('من يخدم هذا الطلب؟'), findsOneWidget);
    expect(_shown(tester), 'مثل النشاط (عند التحصيل)');
    expect(
      _hint(tester),
      'يسأل الكاشير عمّن يخدم الطلب قبل تحصيل المبلغ. '
      'يظهر من سجّلوا حضورهم على دوام أولًا.',
    );
  });

  testWidgets('serve pick: a Free org (no Dawam on its plan) reads the rule\'s '
      'line only, even with the module still listed', (tester) async {
    final s = branchesServer();
    _orgRule(s.db, 'at_charge');
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await _plan(h, _free);
    expect(_hint(tester), _chargeHint);
    expect(_inDialog(find.textContaining(_dawam)), findsNothing);
  });

  testWidgets('serve pick: a paid org with the Dawam module off reads the '
      'rule\'s line only', (tester) async {
    final s = branchesServer();
    _orgRule(s.db, 'at_charge');
    s.db['orgs'].get(SeedIds.sabahOrg)['modules'] = ['pos'];
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await _plan(h, _paid);
    expect(_hint(tester), _chargeHint);
    expect(_inDialog(find.textContaining(_dawam)), findsNothing);
  });

  testWidgets('serve pick: a paid org with Dawam on reads both sentences; Off '
      'never mentions Dawam', (tester) async {
    final s = branchesServer();
    _orgRule(s.db, 'at_charge');
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    await _plan(h, _paid);
    expect(_hint(tester), '$_chargeHint $_dawam');
    expect(_inDialog(find.text('$_chargeHint $_dawam')), findsOneWidget);
    await _choose(h, 'Off');
    expect(_hint(tester), _offHint);
  });

  testWidgets('serve pick: an untouched edit sends the stored rule back', (
    tester,
  ) async {
    final s = branchesServer();
    branchRow(s.db, SeedIds.maadi)['serve_pick'] = 'at_charge';
    final h = await _edit(tester, SeedIds.maadi, s: s);
    await _type(h, 'branch-name', 'Maadi Degla');
    await _submit(h);
    await h.expectToast('Branch updated');
    expect(_patch(h)['serve_pick'], 'at_charge');
    expect(branchRow(s.db, SeedIds.maadi)['serve_pick'], 'at_charge');
  });

  testWidgets('serve pick: a new branch follows the business, so its '
      'follow-up PATCH carries no serve_pick (the POST never does); one with '
      'its own rule gets it there; a warehouse never shows it', (tester) async {
    final h = await pumpBranches(tester, path: '$branchesPath?edit=new');
    expect(_servePick(tester).value, 'inherit');
    expect(_shown(tester), 'Same as the business (Off)');
    await _type(h, 'branch-name', 'Sheikh Zayed');
    await _submit(h);
    await h.expectToast('Branch created');
    expect(_post(h).containsKey('serve_pick'), isFalse);
    expect(_patch(h).containsKey('serve_pick'), isFalse);
    expect(_patch(h).containsKey('pick_teller_at_checkout'), isFalse);
    expect(branchNamed(h.db!, 'Sheikh Zayed')['serve_pick'], isNull);

    await h.go('$branchesPath?edit=new');
    await _type(h, 'branch-name', 'Obour');
    await _choose(h, 'At handover');
    await _submit(h);
    await h.expectToast('Branch created');
    expect(_post(h).containsKey('serve_pick'), isFalse);
    expect(_patch(h)['serve_pick'], 'at_handover');
    expect(branchNamed(h.db!, 'Obour')['serve_pick'], 'at_handover');

    await h.go('$branchesPath?edit=new-warehouse');
    expect(field('branch-serve-pick'), findsNothing);
    expect(_inDialog(find.text("Who's serving?")), findsNothing);
  });

  testWidgets('an edit re-seeds from a refresh until it is changed', (
    tester,
  ) async {
    final s = branchesServer();
    final h = await _edit(tester, SeedIds.zamalek, s: s);
    final bus = h.container.read(realtimeBusProvider);
    branchRow(s.db, SeedIds.zamalek)['name'] = 'Zamalek Nile';
    bus.invalidate(const ['/branches']);
    await h.settle();
    expect(fieldText(tester, 'branch-name'), 'Zamalek Nile');
    await _type(h, 'branch-phone', '0227350000');
    branchRow(s.db, SeedIds.zamalek)['name'] = 'Zamalek Corniche';
    bus.invalidate(const ['/branches']);
    await h.settle();
    expect(fieldText(tester, 'branch-name'), 'Zamalek Nile');
    await _submit(h);
    expect(_patch(h)['name'], 'Zamalek Nile');
    await h.flushTimers();
  });
}
