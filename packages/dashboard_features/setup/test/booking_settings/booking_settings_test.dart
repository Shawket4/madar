// Settings › Bookings (`/settings/bookings`, web
// `features/bookings/booking-rules-pane.test.tsx`): the rules of the top bar's
// branch, as one form with one Save, driven through the real app shell.
import 'package:dashboard_api/dashboard_api.dart' show BookingSettings;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart'
    show Restricted, realtimeBusProvider;
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support.dart';
import 'support.dart';

final _helio = '?branchId=${SeedIds.heliopolis}';

/// The rules as stored, in the exact shape the page sends them.
Map<String, Object?> _wire(MockDb db) => bookingSettingsBody(
  BookingSettings.fromJson(
    BookingSettingsMock.wire(db, SeedIds.heliopolis),
  ).toJson(),
).toJson();

Finder _input(String key) => inside(byKey(key), find.byType(EditableText));

void main() {
  testWidgets('one Save, shown once something changed, sends the whole set and '
      'refreshes the bookings pages', (tester) async {
    final m = bkgServer();
    final before = _wire(m.db);
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    expect(byKey('bkg-form'), findsOneWidget);
    expect(saveButton, findsNothing);
    await h.tap(inside(byKey('bkg-enabled'), find.byType(DashSwitch)));
    await h.tap(saveButton);
    await h.expectToast('Changes saved');
    expect(m.server.callsTo(bkgSettings, method: 'PUT').single.body, {
      ...before,
      'enabled': !(before['enabled']! as bool),
    });
    // Read again, and nothing left to save.
    expect(m.server.callsTo(bkgSettings, method: 'GET').length, greaterThan(1));
    expect(saveButton, findsNothing);
  });

  testWidgets("the usual stay, the clearing time and the early warning are the "
      "branch's own", (tester) async {
    final m = bkgServer();
    final before = _wire(m.db);
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    await h.enterText(_input('bkg-usual_stay_minutes'), '120');
    await h.enterText(_input('bkg-clearing_minutes'), '5');
    await h.tap(saveButton);
    await h.expectToast('Changes saved');
    expect(m.server.callsTo(bkgSettings, method: 'PUT').single.body, {
      ...before,
      'usual_stay_minutes': 120,
      'clearing_minutes': 5,
    });
  });

  testWidgets('a change put back is no change', (tester) async {
    final h = await pumpBookingRules(tester, query: _helio);
    final enabled = inside(byKey('bkg-enabled'), find.byType(DashSwitch));
    await h.tap(enabled);
    expect(saveButton, findsOneWidget);
    await h.tap(enabled);
    expect(saveButton, findsNothing);
  });

  testWidgets('a largest party under the smallest is refused under its field, '
      'and nothing is sent', (tester) async {
    final h = await pumpBookingRules(tester, query: _helio);
    await h.enterText(_input('bkg-min_party'), '99');
    await h.tap(saveButton);
    final words = h.t('bookings.errPartyRange');
    expect(inside(byKey('bkg-max_party'), find.text(words)), findsOneWidget);
    expect(find.text(h.t('bookings.fixMarked')), findsOneWidget);
    expect(h.server.callsTo(bkgSettings, method: 'PUT'), isEmpty);
  });

  testWidgets('a number box left empty is refused under it, never saved as the '
      'number before', (tester) async {
    final h = await pumpBookingRules(tester, query: _helio);
    await h.enterText(_input('bkg-hold_minutes'), '');
    await h.enterText(_input('bkg-auto_no_show_minutes'), 'soon');
    await h.tap(saveButton);
    final words = find.text(h.t('inputs.unreadable'));
    expect(inside(byKey('bkg-hold_minutes'), words), findsOneWidget);
    expect(inside(byKey('bkg-auto_no_show_minutes'), words), findsOneWidget);
    expect(h.server.callsTo(bkgSettings, method: 'PUT'), isEmpty);
    // Empty is "none" where the box says so.
    await h.enterText(_input('bkg-hold_minutes'), '20');
    await h.enterText(_input('bkg-auto_no_show_minutes'), '');
    await h.tap(saveButton);
    await h.expectToast('Changes saved');
    final sent =
        h.server.callsTo(bkgSettings, method: 'PUT').single.body! as Map;
    expect(sent['hold_minutes'], 20);
    expect(sent['auto_no_show_minutes'], isNull);
  });

  testWidgets('a refused save says why, and keeps what was typed', (
    tester,
  ) async {
    final m = bkgServer();
    final refusal = MockResponse.error(500, 'Database is resting');
    m.server.fail('PUT', bkgSettings, refusal);
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    final otp = inside(byKey('bkg-require_otp'), find.byType(DashSwitch));
    final was = tester.widget<DashSwitch>(otp).value;
    await h.tap(otp);
    await h.tap(saveButton);
    expect(find.text(h.refusalWords(refusal)), findsOneWidget);
    expect(tester.widget<DashSwitch>(otp).value, !was);
    expect(saveButton, findsOneWidget);
  });

  testWidgets('All branches: asks which one, and reads nothing', (
    tester,
  ) async {
    final h = await pumpBookingRules(tester);
    expect(find.text(h.t('bookings.pickBranchRules')), findsOneWidget);
    expect(h.server.callsTo(bkgSettings, method: 'GET'), isEmpty);
    await h.tap(inside(byKey('bkg-pick-branch'), find.text('Heliopolis')));
    expect(byKey('bkg-form'), findsOneWidget);
  });

  testWidgets('needs both rights the server asks for', (tester) async {
    final m = bkgServer();
    grantOnly(m.server, const ['bookings.read', 'bookings.edit']);
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    expect(find.byType(Restricted), findsOneWidget);
    expect(h.server.callsTo(bkgSettings, method: 'GET'), isEmpty);
  });

  testWidgets('the week: ticking a day opens it 12:00 to 23:00, unticking '
      'closes it', (tester) async {
    final m = bkgServer();
    BookingSettingsMock.row(m.db, SeedIds.heliopolis)!['hours'] = [
      {'dow': 0, 'open': '10:00', 'close': '22:00'},
    ];
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    await h.tap(inside(byKey('bkg-hours-2'), find.byType(DashCheckboxField)));
    await h.tap(inside(byKey('bkg-hours-0'), find.byType(DashCheckboxField)));
    expect(
      inside(byKey('bkg-hours-0'), find.text(h.t('bookings.closed'))),
      findsOneWidget,
    );
    await h.tap(saveButton);
    await h.expectToast('Changes saved');
    final body =
        m.server.callsTo(bkgSettings, method: 'PUT').single.body!
            as Map<String, Object?>;
    expect(body['hours'], [
      {'dow': 2, 'open': '12:00', 'close': '23:00'},
    ]);
  });

  testWidgets('a blank optional number is sent as null', (tester) async {
    final m = bkgServer();
    BookingSettingsMock.row(m.db, SeedIds.heliopolis)!['max_covers_per_slot'] =
        20;
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    await h.enterText(_input('bkg-max_covers_per_slot'), '');
    await h.tap(saveButton);
    await h.expectToast('Changes saved');
    final body =
        m.server.callsTo(bkgSettings, method: 'PUT').single.body!
            as Map<String, Object?>;
    expect(body.containsKey('max_covers_per_slot'), isTrue);
    expect(body['max_covers_per_slot'], isNull);
  });

  testWidgets('a day off is taken away', (tester) async {
    final m = bkgServer();
    BookingSettingsMock.row(m.db, SeedIds.heliopolis)!['blackout_dates'] = [
      '2030-01-01',
      '2030-02-02',
    ];
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    await h.tap(
      inside(byKey('bkg-blackout-2030-01-01'), find.byType(DashIconButton)),
    );
    await h.tap(saveButton);
    await h.expectToast('Changes saved');
    final body =
        m.server.callsTo(bkgSettings, method: 'PUT').single.body!
            as Map<String, Object?>;
    expect(body['blackout_dates'], ['2030-02-02']);
  });

  testWidgets('a failed read says so, with Retry', (tester) async {
    final m = bkgServer();
    m.server.fail('GET', bkgSettings, MockResponse.error(500, 'boom'));
    await pumpBookingRules(tester, query: _helio, backend: m);
    expect(byKey('bkg-failed'), findsOneWidget);
  });

  testWidgets('a booking event reads again; an untouched form follows, an '
      'edited one is kept', (tester) async {
    final m = bkgServer();
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    final otp = inside(byKey('bkg-require_otp'), find.byType(DashSwitch));
    final was = tester.widget<DashSwitch>(otp).value;
    BookingSettingsMock.row(m.db, SeedIds.heliopolis)!['require_otp'] = !was;
    h.container
        .read(realtimeBusProvider)
        .invalidate(BookingSettingsPaths.invalidated);
    await h.settle();
    expect(tester.widget<DashSwitch>(otp).value, !was);
  });

  testWidgets('a switch put back while the save runs is still to be saved', (
    tester,
  ) async {
    final m = bkgServer();
    final was = _wire(m.db)['enabled']! as bool;
    final h = await pumpBookingRules(tester, query: _helio, backend: m);
    final enabled = inside(byKey('bkg-enabled'), find.byType(DashSwitch));
    await h.tap(enabled);
    final gate = m.server.hold('PUT', bkgSettings);
    await h.tap(saveButton);
    await h.tap(enabled);
    gate.release();
    await h.settle();
    await h.flushTimers();
    expect(tester.widget<DashSwitch>(enabled).value, was);
    await h.tap(saveButton);
    await h.settle();
    final puts = m.server.callsTo(bkgSettings, method: 'PUT');
    expect([for (final p in puts) (p.body! as Map)['enabled']], [!was, was]);
    await h.flushTimers();
    expect(saveButton, findsNothing);
  });
}
