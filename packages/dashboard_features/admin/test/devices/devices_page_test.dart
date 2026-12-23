// `/devices`, the Devices view and the Edit device dialog, driven through
// the real app shell (inventory rows ADM-DEV-001..013, -020, -029; the codes
// are in activation_codes_test.dart, the Client versions view in
// client_versions_test.dart).
import 'package:dashboard_admin/src/area_seed.dart';
import 'package:dashboard_admin/src/devices/devices_data.dart';
import 'package:dashboard_admin/src/devices/devices_table.dart';
import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support.dart';

final _zamalek = atBranch(SeedIds.zamalek);

/// The pencil (named [label]) of the [index]th row.
Finder editButton([int index = 0, String label = 'Edit']) => find
    .byWidgetPredicate((w) => w is DashIconButton && w.semanticLabel == label)
    .at(index);

/// The open dialog's field [key].
Finder field(String key) => find.byKey(ValueKey(key));

Device _device(
  String code, {
  String branch = 'heliopolis',
  String? label,
  String kind = 'pos',
  String? platform,
  String? version,
  String? keyedBy,
  DateTime? keySeen,
  String? keyResetBy,
}) => Device(
  credentialSeenAt: keySeen,
  credentialSeenResetByName: keyResetBy,
  credentialSeenResetAt: keyResetBy == null
      ? null
      : DateTime.utc(2026, 12, 12, 7),
  credentialKeyedByName: keyedBy,
  credentialKeyedAt: keyedBy == null ? null : DateTime.utc(2026, 12, 12, 9),
  id: mockUuid('device:test:$branch:$code'),
  orgId: SeedIds.sabahOrg,
  branchId: MockSeed.branchIdOf(branch),
  code: code,
  codeConflict: false,
  kind: DeviceKind.fromJson(kind),
  label: label,
  platform: platform,
  appVersion: version,
  firstSeenAt: DateTime.utc(2026, 9, 1, 8),
  lastSeenAt: DateTime.utc(2026, 10, 8, 6, 30),
);

final _devicesTable = find.byType(DevicesTable);
final _devicesPager = find.descendant(
  of: _devicesTable,
  matching: find.byType(DashPagination),
);

void main() {
  group('nav, header, module', () {
    testWidgets('ADM-DEV-001 the nav leaf: branches.edit or till.open, POS '
        'orgs only', (tester) async {
      final leaf = navLeaves().firstWhere((l) => l.to == '/devices');
      for (final (persona, shown) in [
        (Persona.owner, true),
        (Persona.manager, true),
        (Persona.limited, false),
        (Persona.dawamOnly, false),
      ]) {
        final h = await pumpDevices(tester, persona: persona);
        h.allowUnmatched = persona == Persona.dawamOnly;
        expect(
          h.container.read(navLeafVisibleProvider)(leaf),
          shown,
          reason: persona.name,
        );
      }
    });

    testWidgets('ADM-DEV-001 a Dawam-only org meets the module gate, and no '
        'device is read', (tester) async {
      final h = await pumpDevices(tester, persona: Persona.dawamOnly);
      expect(find.text(h.t('dawam.moduleOffTitle')), findsOneWidget);
      expect(h.server.callsTo(DevicesRoutes.devices), isEmpty);
      expect(h.server.callsTo(DevicesRoutes.clients), isEmpty);
    });

    testWidgets('ADM-DEV-002 title, subtitle and the Devices / Client '
        'versions switch held in the URL', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      expect(find.text('Devices'), findsWidgets);
      expect(
        find.text('Tills and kitchen screens set up at this branch.'),
        findsOneWidget,
      );
      final view = find.byKey(const ValueKey('devices-view'));
      expect(
        find.descendant(of: view, matching: find.text('Devices')),
        findsOneWidget,
      );
      await h.tap(
        find.descendant(of: view, matching: find.text('Client versions')),
      );
      expect(h.location.queryParameters['view'], 'clients');
      expect(h.location.queryParameters['branchId'], SeedIds.zamalek);
      expect(find.text('Clients seen'), findsOneWidget);
      expect(deviceRows(), findsNothing);
      await h.tap(find.descendant(of: view, matching: find.text('Devices')));
      expect(h.location.queryParameters.containsKey('view'), isFalse);
      expect(deviceRows(), findsNWidgets(5));
    });
  });

  group('the Devices view', () {
    testWidgets('ADM-DEV-003 no branch picked: "Select a branch", nothing '
        'read', (tester) async {
      final h = await pumpDevices(tester);
      expect(find.text('Select a branch to view its tills'), findsOneWidget);
      expect(find.text('Devices are registered per branch.'), findsOneWidget);
      expect(h.server.callsTo(DevicesRoutes.devices), isEmpty);
      expect(h.server.callsTo(DevicesRoutes.codes), isEmpty);
      expect(find.text('Activation codes'), findsNothing);
    });

    testWidgets('ADM-DEV-003 a branch manager without a branch in the link '
        'sees the same', (tester) async {
      final h = await pumpDevices(tester, persona: Persona.manager);
      expect(find.text('Select a branch to view its tills'), findsOneWidget);
      expect(h.server.callsTo(DevicesRoutes.devices), isEmpty);
    });

    testWidgets(
      'ADM-DEV-004 the branch\'s devices, no pager for a few, no search, no '
      'Columns menu',
      (tester) async {
        final h = await pumpDevices(tester, query: _zamalek);
        final calls = h.server.callsTo(DevicesRoutes.devices);
        expect(calls, hasLength(1));
        expect(calls.single.query['branch_id'], [SeedIds.zamalek]);
        expect(deviceRows(), findsNWidgets(5));
        for (final code in ['K1', 'T1', 'T2', 'W1', 'W2']) {
          expect(find.text(code), findsOneWidget);
        }
        expect(find.byType(DashSearchInput), findsNothing);
        expect(find.text('Columns'), findsNothing);
        expect(_devicesPager, findsNothing);
      },
    );

    for (final lang in ['en', 'ar']) {
      testWidgets('ADM-DEV-004/009/015/017 at tablet width ($lang) every '
          'column fits: Last seen, each pencil and Withdraw show without '
          'scrolling sideways', (tester) async {
        final h = await pumpDevices(
          tester,
          query: _zamalek,
          size: DashSize.tablet,
          locale: lang,
        );
        final lastSeen = h.t('devices.lastSeen').toUpperCase();
        expect(
          find
              .descendant(
                of: find.byType(DevicesTable),
                matching: find.text(lastSeen),
              )
              .hitTestable(),
          findsOneWidget,
        );
        expect(
          find
              .byWidgetPredicate(
                (w) =>
                    w is DashIconButton &&
                    w.semanticLabel == h.t('common.edit'),
              )
              .hitTestable(),
          findsNWidgets(5),
        );
        final withdraw = find.descendant(
          of: find.byKey(const ValueKey('codes-table')),
          matching: find.text(h.t('devices.activation.revoke')),
        );
        // Scrolls down only: a column pushed off the side never shows.
        await h.scrollUntilVisible(withdraw);
        expect(withdraw.hitTestable(), findsOneWidget);
        expect(
          find
              .descendant(
                of: find.byKey(const ValueKey('codes-table')),
                matching: find.text(
                  h.t('devices.activation.when').toUpperCase(),
                ),
              )
              .hitTestable(),
          findsOneWidget,
        );
      });
    }

    testWidgets('ADM-DEV-004 more than a page of devices pages', (
      tester,
    ) async {
      final b = DevicesBackend();
      b.devices.insertAll([
        for (var i = 1; i <= 21; i++) _device('P$i', label: 'Pad $i').toJson(),
      ]);
      DashHarness.pageSizeForTest = 10;
      final h = await pumpDevices(
        tester,
        query: atBranch(SeedIds.heliopolis),
        backend: b,
      );
      expect(deviceRows(), findsNWidgets(10));
      expect(dashPagerPage(tester, of: _devicesTable), 'Page 1 of 3');
      final next = find.descendant(
        of: _devicesTable,
        matching: find.byWidgetPredicate(
          (w) => w is DashIconButton && w.semanticLabel == 'Next',
        ),
      );
      await h.tap(next);
      expect(dashPagerPage(tester, of: _devicesTable), 'Page 2 of 3');
      expect(deviceRows(), findsNWidgets(10));
      await h.tap(next);
      expect(dashPagerPage(tester, of: _devicesTable), 'Page 3 of 3');
      expect(deviceRows(), findsNWidgets(3));
    });

    testWidgets('ADM-DEV-005 the code, and a warning only where another '
        'device uses it', (tester) async {
      await pumpDevices(tester, query: atBranch(SeedIds.newCairo));
      expect(deviceRows(), findsNWidgets(3));
      expect(find.text('Another device uses this code'), findsNWidgets(2));
      expect(
        find.byKey(
          ValueKey('code-conflict-${AdminSeed.deviceId('new-cairo', 'T1')}'),
        ),
        findsNothing,
      );
      for (final id in [
        AdminSeed.deviceId('new-cairo', 'T2'),
        AdminSeed.deviceId('new-cairo', 'T2-b'),
      ]) {
        expect(find.byKey(ValueKey('code-conflict-$id')), findsOneWidget);
      }
    });

    // Till trust, review round 1 (S1): who keyed a till by signing in on it.
    testWidgets('a till keyed on the tablet names who did it', (tester) async {
      final b = DevicesBackend();
      b.devices.insertAll([
        _device('K1', label: 'Front', keyedBy: 'Mona').toJson(),
        _device('K2', label: 'Back').toJson(),
      ]);
      await pumpDevices(
        tester,
        query: atBranch(SeedIds.heliopolis),
        backend: b,
      );
      final keyed = mockUuid('device:test:heliopolis:K1');
      final plain = mockUuid('device:test:heliopolis:K2');
      expect(find.byKey(ValueKey('device-keyed-$keyed')), findsOneWidget);
      expect(find.textContaining('Keyed on the till by Mona'), findsOneWidget);
      expect(find.byKey(ValueKey('device-keyed-$plain')), findsNothing);
    });

    // Till trust T1b (R4-S2): a till that has shown its own key must keep
    // showing it; the owner resets that from its dialog.
    testWidgets('the owner resets a till\'s key check; no one else sees it', (
      tester,
    ) async {
      for (final (persona, sees) in [
        (Persona.owner, true),
        (Persona.manager, false),
      ]) {
        final b = DevicesBackend(persona: persona);
        b.devices.insertAll([
          _device(
            'K1',
            branch: 'zamalek',
            label: 'Front',
            keySeen: DateTime.utc(2026, 12, 11, 9),
          ).toJson(),
        ]);
        final h = await pumpDevices(
          tester,
          persona: persona,
          query: _zamalek,
          backend: b,
        );
        await h.tap(top('Front'));
        expect(
          find.byKey(const ValueKey('device-key-check')),
          sees ? findsOneWidget : findsNothing,
          reason: '$persona',
        );
        if (!sees) continue;
        await h.tap(find.byKey(const ValueKey('device-key-check-reset')));
        final id = mockUuid('device:test:zamalek:K1');
        final call = h.server.callsTo(DevicesRoutes.keyCheckReset).single;
        expect(call.method, 'POST');
        expect(call.path, '/devices/$id/credential-seen/reset');
        expect(b.devices.find(id)!['credential_seen_at'], isNull);
        expect(find.text('Edit device'), findsNothing);
        await h.expectToast('Key check reset');
      }
    });

    testWidgets('a reset key check names who last reset it', (tester) async {
      final b = DevicesBackend();
      b.devices.insertAll([
        _device('R1', label: 'Front', keyResetBy: 'Shawky').toJson(),
        _device('R2', label: 'Back').toJson(),
      ]);
      await pumpDevices(
        tester,
        query: atBranch(SeedIds.heliopolis),
        backend: b,
      );
      final reset = mockUuid('device:test:heliopolis:R1');
      final plain = mockUuid('device:test:heliopolis:R2');
      expect(find.byKey(ValueKey('device-key-reset-$reset')), findsOneWidget);
      expect(
        find.textContaining('Key check last reset by Shawky'),
        findsOneWidget,
      );
      expect(find.byKey(ValueKey('device-key-reset-$plain')), findsNothing);
    });

    testWidgets('ADM-DEV-006 Name, Type, App: "—" when missing, an unknown '
        'kind as sent', (tester) async {
      final b = DevicesBackend();
      b.devices.insertAll([
        _device('P1', kind: 'printer').toJson(),
        // Registered as a waiter's tablet: it runs the till app, so it is one.
        _device(
          'P2',
          label: 'Drive window',
          platform: 'android',
          kind: 'waiter',
        ).toJson(),
      ]);
      await pumpDevices(
        tester,
        query: atBranch(SeedIds.heliopolis),
        backend: b,
      );
      // In the devices table (the page's other sections repeat words).
      Finder inTable(String text) => find.descendant(
        of: find.byType(DevicesTable),
        matching: find.text(text),
      );
      // The table draws its headers in capitals.
      for (final header in ['Code', 'Name', 'Type', 'App', 'Status']) {
        expect(
          find.descendant(
            of: find.byType(DevicesTable),
            matching: find.text(header.toUpperCase()),
          ),
          findsOneWidget,
          reason: header,
        );
      }
      expect(inTable('Kitchen screen'), findsNWidgets(2));
      expect(inTable('Till'), findsNWidgets(2));
      expect(inTable('Waiter'), findsNothing);
      expect(inTable('printer'), findsOneWidget);
      expect(inTable('linux · 0.4.2'), findsOneWidget);
      expect(inTable('android · 0.12.4'), findsOneWidget);
      expect(inTable('android'), findsOneWidget);
      // P1: no name and no app.
      expect(inTable('—'), findsNWidgets(2));
      expect(inTable('Drive window'), findsOneWidget);
    });

    testWidgets('ADM-DEV-007 Status: Retired / Active; Last seen as a '
        'stamp', (tester) async {
      await pumpDevices(tester, query: atBranch(SeedIds.maadi));
      expect(find.text('Retired'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('LAST SEEN'), findsOneWidget);
      // T1 8 minutes ago (today: the time only); T9 on 19 Aug 18:40 UTC.
      expect(textHas('09:52 AM'), findsOneWidget);
      expect(stampShown('19 Aug · 09:40 PM'), findsOneWidget);
    });

    testWidgets('ADM-DEV-008 loading draws skeleton rows', (tester) async {
      final b = DevicesBackend();
      final gate = b.server.hold('GET', DevicesRoutes.devices);
      final h = await pumpDevices(tester, query: _zamalek, backend: b);
      expect(deviceRows(), findsNothing);
      expect(find.text('No devices yet'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(DevicesTable),
          matching: find.byType(DashSkeleton),
        ),
        findsWidgets,
      );
      expect(find.byType(DashErrorState), findsNothing);
      gate.release();
      await h.settle();
      expect(deviceRows(), findsNWidgets(5));
    });

    testWidgets('ADM-DEV-008 a failed load: the error and Retry', (
      tester,
    ) async {
      final b = DevicesBackend();
      b.server.fail(
        'GET',
        DevicesRoutes.devices,
        MockResponse.error(500, 'Internal error'),
      );
      final h = await pumpDevices(tester, query: _zamalek, backend: b);
      expect(find.text("Couldn't load this"), findsOneWidget);
      expect(find.text('Internal error'), findsOneWidget);
      expect(find.text('No devices yet'), findsNothing);
      final gate = b.server.hold('GET', DevicesRoutes.devices);
      await h.tapText('Retry');
      // Retrying: the table's Retry spins.
      expect(
        tester.widget<DashErrorState>(find.byType(DashErrorState)).retrying,
        isTrue,
      );
      gate.release();
      await h.settle();
      expect(deviceRows(), findsNWidgets(5));
      expect(h.server.callsTo(DevicesRoutes.devices), hasLength(2));
    });

    testWidgets('ADM-DEV-008 no devices: the empty state', (tester) async {
      final b = DevicesBackend();
      b.devices.removeWhere((d) => d['branch_id'] == SeedIds.heliopolis);
      await pumpDevices(
        tester,
        query: atBranch(SeedIds.heliopolis),
        backend: b,
      );
      expect(find.text('No devices yet'), findsOneWidget);
      expect(
        find.text(
          'A device appears here the first time it signs in at this branch.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('ADM-DEV-020 another branch in the scope reads its devices '
        'and codes', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      expect(find.text('W2'), findsOneWidget);
      await h.go('/devices${atBranch(SeedIds.newCairo)}');
      final devices = h.server.callsTo(DevicesRoutes.devices);
      final codes = h.server.callsTo(DevicesRoutes.codes, method: 'GET');
      expect(devices.last.query['branch_id'], [SeedIds.newCairo]);
      expect(codes.last.query['branch_id'], [SeedIds.newCairo]);
      expect(find.text('W2'), findsNothing);
      expect(deviceRows(), findsNWidgets(3));
      expect(find.text('6301 8245'), findsOneWidget);
    });
  });

  group('the Edit device dialog', () {
    testWidgets('ADM-DEV-009 a row opens it', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      await h.tap(find.text('Floor tablet'));
      expect(find.text('Edit device'), findsOneWidget);
      expect(find.text('W1'), findsWidgets);
    });

    testWidgets('ADM-DEV-009 the pencil (named "Edit") opens it', (
      tester,
    ) async {
      final h = await pumpDevices(tester, query: _zamalek);
      await h.tap(editButton(1));
      expect(find.text('Edit device'), findsOneWidget);
      final code = tester.widget<DashTextField>(field('device-code'));
      expect(code.value, 'T1');
    });

    testWidgets('ADM-DEV-010 the dialog: code, name, Retired, Cancel / Save', (
      tester,
    ) async {
      final h = await pumpDevices(tester, query: atBranch(SeedIds.maadi));
      await h.tap(find.text('Old counter iPad'));
      expect(find.text('Edit device'), findsOneWidget);
      expect(
        find.text(
          "The code prefixes this device's order numbers, e.g. 36B-12.",
        ),
        findsOneWidget,
      );
      final code = tester.widget<DashTextField>(field('device-code'));
      expect(code.value, 'T9');
      expect(code.mono, isTrue);
      expect(code.maxLength, 6);
      expect(code.label, 'Code');
      final label = tester.widget<DashTextField>(field('device-label'));
      expect(label.value, 'Old counter iPad');
      expect(label.label, 'Name');
      expect(
        find.text(
          'Its code is freed for another device and it leaves the availability lists.',
        ),
        findsOneWidget,
      );
      expect(tester.widget<DashSwitch>(find.byType(DashSwitch)).value, isTrue);
      expect(top('Cancel'), findsOneWidget);
      expect(top('Save'), findsOneWidget);
      await h.shot('devices/edit-dialog');
    });

    testWidgets('ADM-DEV-011 a code that is not 1–6 letters or digits is '
        'refused under the field', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      await h.tap(editButton(1));
      await h.enterText(field('device-code'), 'T-1');
      expect(find.text('1–6 letters or digits'), findsNothing);
      await h.tap(top('Save'));
      expect(find.text('1–6 letters or digits'), findsOneWidget);
      expect(h.server.callsTo(DevicesRoutes.device), isEmpty);
      // Re-checked as it changes; trimmed and uppercased before the check.
      await h.enterText(field('device-code'), ' t1 ');
      expect(find.text('1–6 letters or digits'), findsNothing);
      await h.enterText(field('device-code'), '');
      await h.tap(top('Save'));
      expect(find.text('1–6 letters or digits'), findsOneWidget);
      expect(h.server.callsTo(DevicesRoutes.device), isEmpty);
    });

    testWidgets('ADM-DEV-011 what is typed shows in capitals', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      await h.tap(editButton(1));
      await h.enterText(field('device-code'), 'b7');
      expect(tester.widget<DashTextField>(field('device-code')).value, 'B7');
    });

    testWidgets('ADM-DEV-012 Save sends {code, label, retired}; "Saved", '
        'closed, devices and tills refetched', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      final stale = watchInvalidations(h);
      final reads = h.server.callsTo(DevicesRoutes.devices).length;
      await h.tap(editButton(1));
      await h.enterText(field('device-code'), ' t5 ');
      await h.enterText(field('device-label'), '  Window  ');
      await h.tap(find.byKey(const ValueKey('device-retired')));
      await h.tap(top('Save'));
      final patch = h.server.callsTo(DevicesRoutes.device).single;
      expect(patch.method, 'PATCH');
      expect(patch.path, '/devices/${AdminSeed.deviceId('zamalek', 'T1')}');
      expect(patch.body, {'code': 'T5', 'label': 'Window', 'retired': true});
      expect(find.text('Edit device'), findsNothing);
      expect(stale, [
        ['/devices', '/tills'],
      ]);
      expect(h.server.callsTo(DevicesRoutes.devices).length, reads + 1);
      expect(find.text('T5'), findsOneWidget);
      expect(find.text('Retired'), findsOneWidget);
      await h.expectToast('Saved');
    });

    testWidgets('ADM-DEV-012 a blank name is sent as null', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      await h.tap(editButton(1));
      await h.enterText(field('device-label'), '   ');
      await h.tap(top('Save'));
      expect(h.server.callsTo(DevicesRoutes.device).single.body, {
        'code': 'T1',
        'label': null,
        'retired': false,
      });
      await h.expectToast('Saved');
      expect(find.text('Counter 1'), findsNothing);
    });

    testWidgets('ADM-DEV-012 a refusal (a code another device uses) toasts '
        'and keeps the dialog', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      await h.tap(editButton(1));
      await h.enterText(field('device-code'), 'K1');
      await h.tap(top('Save'));
      expect(h.server.callsTo(DevicesRoutes.device).single.status, 409);
      // The supplement's words when the tables have them, else the
      // server's sentence (never with its "Conflict: " kind).
      final refusal = MockResponse.conflict(
        'Another device at this branch uses that code',
        code: 'DEVICE_CODE_TAKEN',
      );
      expect(find.text(wordsFor(h, refusal)), findsOneWidget);
      expect(find.text('Edit device'), findsOneWidget);
      expect(
        tester
            .widget<DashButton>(find.byKey(const ValueKey('device-save')))
            .loading,
        isFalse,
      );
      await h.flushTimers();
    });

    testWidgets('ADM-DEV-012 Save spins while the answer is on its way', (
      tester,
    ) async {
      final b = DevicesBackend();
      final gate = b.server.hold('PATCH', DevicesRoutes.device);
      final h = await pumpDevices(tester, query: _zamalek, backend: b);
      await h.tap(editButton(1));
      await h.tap(top('Save'));
      final save = find.byKey(const ValueKey('device-save'));
      expect(tester.widget<DashButton>(save).loading, isTrue);
      gate.release();
      await h.settle();
      expect(find.text('Edit device'), findsNothing);
      await h.expectToast('Saved');
    });

    testWidgets('ADM-DEV-013 till.open only: the list reads, Save is refused, '
        'no activation codes', (tester) async {
      final h = await pumpDevices(
        tester,
        persona: Persona.manager,
        query: _zamalek,
      );
      expect(deviceRows(), findsNWidgets(5));
      expect(find.text('Activation codes'), findsNothing);
      expect(h.server.callsTo(DevicesRoutes.codes), isEmpty);
      await h.tap(editButton(1));
      await h.tap(top('Save'));
      expect(h.server.callsTo(DevicesRoutes.device).single.status, 403);
      expect(
        find.text("You don't have permission to perform this action."),
        findsOneWidget,
      );
      expect(find.text('Edit device'), findsOneWidget);
      await h.flushTimers();
    });

    testWidgets('ADM-DEV-013 in Arabic the refusal reads in Arabic', (
      tester,
    ) async {
      final h = await pumpDevices(
        tester,
        persona: Persona.manager,
        query: _zamalek,
        locale: 'ar',
      );
      await h.tap(editButton(1, h.t('common.edit')));
      await h.tap(top(h.t('common.save')));
      expect(find.text(h.t('errors.unauthorized')), findsOneWidget);
      await h.flushTimers();
    });

    testWidgets('ADM-DEV-029 Escape, a tap outside, × and Cancel each close '
        'it; it re-fills on every open; no URL', (tester) async {
      final h = await pumpDevices(tester, query: _zamalek);
      final before = h.location;
      Future<void> open() async {
        await h.tap(editButton(1));
        expect(find.text('Edit device'), findsOneWidget);
        expect(h.location, before);
      }

      await open();
      await h.enterText(field('device-code'), 'ZZ');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await h.settle();
      expect(find.text('Edit device'), findsNothing);

      await open();
      expect(
        tester.widget<DashTextField>(field('device-code')).value,
        'T1',
        reason: 're-filled from the device',
      );
      await tester.tapAt(const Offset(8, 450));
      await h.settle();
      expect(find.text('Edit device'), findsNothing);

      await open();
      await h.tap(
        find
            .byWidgetPredicate(
              (w) => w is DashIconButton && w.semanticLabel == 'Close',
            )
            .hitTestable(),
      );
      expect(find.text('Edit device'), findsNothing);

      await open();
      await h.tap(top('Cancel'));
      expect(find.text('Edit device'), findsNothing);
      expect(h.server.callsTo(DevicesRoutes.device), isEmpty);
    });

    testWidgets('ADM-DEV-029 Cancel stays enabled while saving; the answer '
        'still lands', (tester) async {
      final b = DevicesBackend();
      final gate = b.server.hold('PATCH', DevicesRoutes.device);
      final h = await pumpDevices(tester, query: _zamalek, backend: b);
      await h.tap(editButton(1));
      await h.enterText(field('device-code'), 'T7');
      await h.tap(top('Save'));
      final cancel = tester.widget<DashButton>(
        find.byKey(const ValueKey('device-cancel')),
      );
      expect(cancel.onPressed, isNotNull);
      expect(cancel.loading, isFalse);
      await h.tap(top('Cancel'));
      expect(find.text('Edit device'), findsNothing);
      gate.release();
      await h.settle();
      expect(find.text('T7'), findsOneWidget);
      await h.expectToast('Saved');
    });

    testWidgets('ADM-DEV-029 a refresh that lands re-seeds the dialog until '
        'it is edited', (tester) async {
      final b = DevicesBackend();
      final h = await pumpDevices(tester, query: _zamalek, backend: b);
      final bus = h.container.read(realtimeBusProvider);
      String label() =>
          tester.widget<DashTextField>(field('device-label')).value;
      await h.tap(editButton(1));
      final id = AdminSeed.deviceId('zamalek', 'T1');
      b.devices.update(id, {'label': 'Front till'});
      bus.invalidate(const ['/devices']);
      await h.settle();
      expect(label(), 'Front till');
      await h.enterText(field('device-label'), 'Mine');
      b.devices.update(id, {'label': 'Theirs'});
      bus.invalidate(const ['/devices']);
      await h.settle();
      expect(label(), 'Mine');
      await h.tap(top('Save'));
      expect(
        h.server.callsTo(DevicesRoutes.device).single.body,
        containsPair('label', 'Mine'),
      );
      await h.expectToast('Saved');
    });
  });

  test('ADM-DEV-028 DevicesSearch.parse validates the URL', () {
    expect(
      DevicesSearch.parse({'view': 'clients', 'days': '30', 'all': 'true'}),
      const DevicesSearch(view: DevicesView.clients, days: 30, all: true),
    );
    expect(
      DevicesSearch.parse({'view': 'x', 'days': '5'}),
      const DevicesSearch(),
    );
    expect(DevicesSearch.parse({'all': 'yes'}).legacyOnly, isTrue);
    expect(DevicesSearch.parse({'days': '14'}).days, 14);
    expect(DevicesSearch.parse({}).effectiveDays, 14);
  });

  test('ADM-DEV-015 groupActivationCode', () {
    expect(groupActivationCode('40721958'), '4072 1958');
    expect(groupActivationCode('123'), '123');
  });
}
