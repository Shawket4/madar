// Driven tests of the Requests inbox (`/staff/requests`): one per
// TEAM-REQ row of the list and its decisions, plus the area-wide TEAM-ALL
// rows the page carries. The forms are in requests_dialogs_test.dart.
import 'package:dashboard_api/dashboard_api.dart' hide Column;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart' show DashSidebar;
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:dashboard_team/src/area_seed.dart';
import 'package:dashboard_team/src/requests/history_tab.dart';
import 'package:dashboard_team/src/requests/requests_providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../menu_support.dart';
import 'requests_support.dart';

const String _youssef = 'Renewing my national ID';
const String _salma = "My sister's wedding";

Finder _inSidebar(String text) =>
    find.descendant(of: find.byType(DashSidebar), matching: find.text(text));

Finder _listed(String option) => find
    .descendant(
      of: find.byWidgetPredicate(
        (w) => w.runtimeType.toString().startsWith('DashOptionList'),
      ),
      matching: find.text(option),
    )
    .last;

List<StaffRequest> _shown(WidgetTester tester) => [
  for (final r in tester.widgetList<RequestRow>(
    inPage(find.byType(RequestRow)),
  ))
    r.request,
];

void main() {
  // ── header and filters ──────────────────────────────────────────────────

  testWidgets('TEAM-REQ-001 header: title, words, both tabs and New request', (
    tester,
  ) async {
    final h = await pumpRequests(tester);
    expect(pageText('Requests'), findsWidgets);
    expect(pageText(h.t('staff.historySubtitle')), findsOneWidget);
    expect(pageText('Waiting'), findsOneWidget);
    expect(pageText('New request'), findsOneWidget);
  });

  testWidgets('TEAM-REQ-002 the period is the top bar\'s, open at its end '
      'when it runs up to today; a status narrows it', (tester) async {
    final h = await pumpRequests(tester);
    // The last 30 days, and the days still to come.
    expect(lastQuery(h), {
      'from': ['2026-09-09'],
    });
    expect(pageHas('09 Sept 2026'), findsOneWidget);
    expect(
      _shown(tester).map((r) => r.status).toSet(),
      containsAll(['pending', 'approved', 'rejected', 'cancelled']),
    );
    await pickStatus(h, 'Approved');
    expect(lastQuery(h)['status'], ['approved']);
    expect(_shown(tester).map((r) => r.status).toSet(), {'approved'});
    await h.tap(pageText('Clear filters'));
    expect(h.location.query, 'tab=history');
    expect(_shown(tester).map((r) => r.status).toSet().length, greaterThan(1));

    await h.container
        .read(scopeProvider.notifier)
        .setPreset(ScopePreset.yesterday);
    await h.settle();
    expect(lastQuery(h), {
      'from': ['2026-10-07'],
      'to': ['2026-10-07'],
    });
  });

  testWidgets('TEAM-REQ-002 nothing in the period says so', (tester) async {
    final h = await pumpRequests(
      tester,
      edit: (db) => db[TeamTables.requests].clear(),
    );
    expect(pageText(h.t('staff.noRequestsPeriod')), findsOneWidget);
    await pickStatus(h, 'Approved');
    expect(pageText(h.t('staff.noRequestsTitle')), findsOneWidget);
  });

  testWidgets('nothing is approved or rejected here; Waiting decides', (
    tester,
  ) async {
    await pumpRequests(tester);
    expect(rowOf(_youssef), findsOneWidget);
    expect(pageText('Approve'), findsNothing);
    expect(inPage(find.bySemanticsLabel('Reject')), findsNothing);
  });

  testWidgets('an old link that names a filter opens History', (tester) async {
    final h = await pumpRequests(tester);
    await h.go('/staff/requests?status=approved');
    expect(h.location.queryParameters['tab'], 'history');
    expect(lastQuery(h)['status'], ['approved']);
  });

  testWidgets('each tab by its own right: filing alone sees neither, only New '
      'request', (tester) async {
    final s = requestsServer();
    answerAuthz(s.server, const ['hr.leave.create']);
    final h = await pumpRequests(tester, s: s);
    expect(pageText('New request'), findsOneWidget);
    expect(pageText('Waiting'), findsNothing);
    expect(pageText('History'), findsNothing);
    expect(h.server.callsTo(listT), isEmpty);

    final r = requestsServer();
    answerAuthz(r.server, const ['hr.leave.read']);
    final b = await pumpRequests(tester, s: r, path: '/staff/requests');
    // One tab: no row of tabs, History as it is.
    expect(pageText('History'), findsNothing);
    expect(pageText(b.t('staff.historySubtitle')), findsOneWidget);
  });

  testWidgets('without any right the page says who may open it and asks for '
      'nothing', (tester) async {
    final h = await pumpRequests(tester, persona: Persona.limited);
    expect(find.text(h.t('dawam.approvalsNoAccess')), findsOneWidget);
    expect(h.server.callsTo(listT), isEmpty);
  });

  testWidgets('TEAM-REQ-003 kind: every kind, Correction included', (
    tester,
  ) async {
    final h = await pumpRequests(tester);
    await h.tap(pageText('All kinds'));
    for (final k in [
      'Leave',
      'Late arrival',
      'Early departure',
      'Permission',
      'Mission',
      'Correction',
    ]) {
      expect(_listed(k), findsOneWidget, reason: k);
    }
    await h.tap(_listed('Mission'));
    expect(lastQuery(h)['kind'], ['mission']);
    expect(_shown(tester).map((r) => r.kind).toSet(), {'mission'});
  });

  // ── states ──────────────────────────────────────────────────────────────

  testWidgets('TEAM-REQ-004 loading: four skeleton rows, never "nothing"', (
    tester,
  ) async {
    final s = requestsServer();
    final gate = s.server.hold('GET', listT);
    final h = await pumpRequests(tester, s: s);
    expect(inPage(find.byType(RequestsSkeleton)), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RequestsSkeleton),
        matching: find.byType(DashSkeleton),
      ),
      findsNWidgets(12),
    );
    expect(pageText(h.t('dawamOps.noPendingTitle')), findsNothing);
    gate.release();
    await h.settle();
    expect(inPage(find.byType(RequestsSkeleton)), findsNothing);
    expect(rowCount(), greaterThan(0));
  });

  testWidgets('TEAM-REQ-005 error: what failed, why, and Retry asks again', (
    tester,
  ) async {
    final s = requestsServer();
    final boom = MockResponse.error(500, 'The database is busy');
    s.server.fail('GET', listT, boom, times: null);
    final h = await pumpRequests(tester, s: s);
    expect(pageText(h.t('staff.requestsLoadError')), findsOneWidget);
    expect(pageHas(h.refusalWords(boom)), findsOneWidget);
    expect(rowCount(), 0);
    final before = gets(h);
    s.server.clearFailures();
    await h.tap(inPage(find.text('Retry')));
    expect(gets(h), before + 1);
    expect(rowCount(), greaterThan(0));
  });

  // ── rows ────────────────────────────────────────────────────────────────

  testWidgets('TEAM-REQ-010 a row: the kind\'s glyph, name, kind and the '
      'status pill in its tone', (tester) async {
    await pumpRequests(tester);
    expect(inRow(_youssef, find.text('Youssef Samir')), findsOneWidget);
    expect(inRow(_youssef, find.text('Late arrival')), findsOneWidget);
    expect(
      inRow(
        _youssef,
        find.byWidgetPredicate((w) => w is DashIcon && w.name == 'timer'),
      ),
      findsOneWidget,
    );
    final pill = tester.widget<DashStatusPill>(
      inRow(_youssef, find.byType(DashStatusPill)),
    );
    expect((pill.label, pill.tone), ('Pending', DashTone.warning));
    expect(
      inRow(
        _salma,
        find.byWidgetPredicate(
          (w) => w is DashIcon && w.name == 'calendar-off',
        ),
      ),
      findsOneWidget,
    );
    for (final (text, label, tone) in [
      ('Family visit in Tanta', 'Approved', DashTone.success),
      ('Football match', 'Rejected', DashTone.danger),
      ('Moving flats', 'Cancelled', DashTone.neutral),
    ]) {
      final p = tester.widget<DashStatusPill>(
        inRow(text, find.byType(DashStatusPill)),
      );
      expect((p.label, p.tone), (label, tone), reason: text);
    }
  });

  testWidgets('TEAM-REQ-011 meta: window, title, reason, who decided and '
      'their note, who cancelled and why', (tester) async {
    final h = await pumpRequests(
      tester,
      edit: (db) => db[TeamTables.requests].insertAll([
        requestRow(
          id: 'rq-cx',
          employeeKey: 'laila',
          kind: 'leave',
          onDate: day(9),
          status: 'cancelled',
          reason: 'Trip off',
          decidedByName: 'Nour El-Sayed',
          decisionNote: 'Enjoy',
          cancelledBy: SeedIds.user('laila'),
          cancelNote: 'Plans changed',
        ),
        requestRow(
          id: 'rq-cy',
          employeeKey: 'ali',
          kind: 'leave',
          onDate: day(10),
          status: 'cancelled',
          reason: 'Visit gone',
          cancelledBy: SeedIds.user('nobody'),
          cancelNote: 'No longer needed',
        ),
      ]),
    );
    final f = h.container.read(formatProvider);
    String metaOf(String text) => tester
        .widgetList<Text>(inRow(text, find.byType(Text)))
        .map((w) => (w.data ?? '').replaceAll(RegExp('[\u2068\u2069]'), ''))
        .firstWhere((s) => s.contains(text));
    expect(
      metaOf('Family visit in Tanta'),
      contains('Decided by Nour El-Sayed'),
    );
    expect(
      metaOf('Football match'),
      endsWith(
        'Decided by Nour El-Sayed · Two of us are already off that afternoon.',
      ),
    );
    // The server names the canceller; else the employee linked to them.
    expect(metaOf('Moving flats'), endsWith('Cancelled by Ziad Amr'));
    expect(
      metaOf('Trip off'),
      '${f.fmtDate(day(9))} · Trip off · Decided by Nour El-Sayed · Enjoy · '
      'Cancelled by Laila Ehab: Plans changed',
    );
    expect(
      metaOf('Visit gone'),
      endsWith('Visit gone · Cancelled: No longer needed'),
    );
    // A mission's title says what it is.
    expect(
      metaOf('Choosing next month'),
      contains('Supplier visit · Choosing'),
    );
  });

  testWidgets('TEAM-REQ-012 badges: unpaid, the half of a half day, yours, '
      'for the owner, a closed month', (tester) async {
    final h = await pumpRequests(
      tester,
      persona: Persona.manager,
      edit: (db) => db[TeamTables.requests].insertAll([
        requestRow(
          id: 'rq-u',
          employeeKey: 'laila',
          kind: 'excuse',
          onDate: day(2),
          fromTime: '12:00:00',
          toTime: '13:00:00',
          reason: 'Unpaid hour',
          isPaid: false,
        ),
        requestRow(
          id: 'rq-h1',
          employeeKey: 'laila',
          kind: 'leave',
          onDate: day(3),
          isHalfDay: true,
          leaveHalf: 'first',
          reason: 'Morning off',
        ),
        requestRow(
          id: 'rq-h2',
          employeeKey: 'adham',
          kind: 'leave',
          onDate: day(3),
          isHalfDay: true,
          leaveHalf: 'second',
          reason: 'Afternoon off',
        ),
        requestRow(
          id: 'rq-h0',
          employeeKey: 'mariam',
          kind: 'leave',
          onDate: day(3),
          isHalfDay: true,
          reason: 'Some half',
        ),
        requestRow(
          id: 'rq-own',
          employeeKey: 'karim',
          kind: 'late_arrival',
          onDate: day(1),
          toTime: '10:00:00',
          reason: 'Bank first',
        ),
        requestRow(
          id: 'rq-old',
          employeeKey: 'laila',
          kind: 'late_arrival',
          onDate: '2026-09-20',
          toTime: '10:00:00',
          reason: 'Old late note',
        ),
      ]),
    );
    expect(inRow('Unpaid hour', find.text('unpaid')), findsOneWidget);
    expect(
      inRow('Morning off', find.text(h.t('staff.halfFirst'))),
      findsOneWidget,
    );
    expect(
      inRow('Afternoon off', find.text(h.t('staff.halfSecond'))),
      findsOneWidget,
    );
    expect(
      inRow('Some half', find.text(h.t('staff.halfDayUnsaid'))),
      findsOneWidget,
    );
    expect(
      inRow('Bank first', find.text(h.t('staff.yourRequest'))),
      findsOneWidget,
    );
    expect(
      inRow('Bank first', find.text(h.t('staff.toOwner'))),
      findsOneWidget,
    );
    expect(
      inRow('Old late note', find.text(h.t('staff.monthClosedRejectOnly'))),
      findsOneWidget,
    );
    expect(inRow(_youssef, find.text(h.t('staff.yourRequest'))), findsNothing);
  });

  testWidgets('TEAM-REQ-013 the window, kind by kind; times on the 12-hour '
      'clock; a correction says a time it already set once', (tester) async {
    final h = await pumpRequests(
      tester,
      edit: (db) => db[TeamTables.requests].insertAll([
        requestRow(
          id: 'rq-e',
          employeeKey: 'laila',
          kind: 'early_departure',
          onDate: day(2),
          fromTime: '16:30:00',
          reason: 'Leaving early',
        ),
        requestRow(
          id: 'rq-c',
          employeeKey: 'ali',
          kind: 'correction',
          onDate: day(-1),
          fromTime: '09:00:00',
          toTime: '17:45:00',
          reason: 'Forgot to punch',
          recordCheckInAt: DateTime.utc(2026, 10, 7, 6, 12),
          recordCheckOutAt: DateTime.utc(2026, 10, 7, 14, 45),
        ),
        requestRow(
          id: 'rq-hd',
          employeeKey: 'adham',
          kind: 'leave',
          onDate: day(4),
          isHalfDay: true,
          leaveHalf: 'first',
          reason: 'Half off',
        ),
      ]),
    );
    expect(
      pageHas(
        '${h.t('staff.windowLate', args: {'date': _d(h, day(1)), 'time': '08:30 AM'})} · ',
      ),
      findsOneWidget,
    );
    expect(pageHas('· leaving at 04:30 PM ·'), findsOneWidget);
    expect(pageHas('· 12:00 PM–01:00 PM ·'), findsOneWidget);
    // 09:12 → 09:00 changes; 17:45 is already the punch: said once.
    expect(
      pageHas('· in 09:12 AM → 09:00 AM · out 05:45 PM ·'),
      findsOneWidget,
    );
    expect(pageHas('${_d(h, day(4))} · half day'), findsOneWidget);
    expect(
      pageHas('${_d(h, '2026-10-12')} → ${_d(h, '2026-10-13')}'),
      findsOneWidget,
    );
  });

  // ── decisions ───────────────────────────────────────────────────────────

  testWidgets('TEAM-REQ-030 Cancel offered on pending and approved, never on '
      'an approved correction or approved time in a closed month', (
    tester,
  ) async {
    await pumpRequests(
      tester,
      edit: (db) => db[TeamTables.requests].insertAll([
        requestRow(
          id: 'rq-ac',
          employeeKey: 'ali',
          kind: 'correction',
          onDate: day(-1),
          fromTime: '09:00:00',
          status: 'approved',
          reason: 'Punch fixed',
        ),
        requestRow(
          id: 'rq-aold',
          employeeKey: 'ali',
          kind: 'late_arrival',
          onDate: '2026-09-15',
          toTime: '10:00:00',
          status: 'approved',
          reason: 'Old approved',
        ),
      ]),
    );
    bool offers(String text) => offersCancel(tester, text);
    expect(offers(_youssef), isTrue);
    expect(offers('Family visit in Tanta'), isTrue);
    expect(offers('Punch fixed'), isFalse);
    expect(offers('Old approved'), isFalse);
    expect(offers('Football match'), isFalse);
    expect(offers('Moving flats'), isFalse);
  });

  testWidgets('TEAM-REQ-049 a closed month refused reads in Arabic', (
    tester,
  ) async {
    final s = requestsServer();
    final h = await pumpRequests(tester, s: s, locale: 'ar', path: waitingPath);
    s.server.fail(
      'PATCH',
      decideT,
      MockResponse.error(
        409,
        "That month's payroll is approved",
        code: 'PERIOD_CLOSED',
        vars: {'date': day(1), 'paid': false},
      ),
    );
    await h.tap(approveIn(_youssef));
    expect(find.text(h.t('errors.codes.PERIOD_CLOSED')), findsWidgets);
    expect(find.textContaining("payroll is approved"), findsNothing);
    await h.flushTimers();
  });

  testWidgets('TEAM-REQ-050 phone: the words keep the width, the pill and '
      'buttons sit under them', (tester) async {
    await pumpRequests(tester, size: DashSize.phone);
    final name = tester.getRect(inRow(_youssef, find.text('Youssef Samir')));
    final pill = tester.getRect(inRow(_youssef, find.byType(DashStatusPill)));
    expect(pill.top, greaterThan(name.bottom));
    await pumpRequests(tester, size: DashSize.tablet);
    final n2 = tester.getRect(inRow(_youssef, find.text('Youssef Samir')));
    final p2 = tester.getRect(inRow(_youssef, find.byType(DashStatusPill)));
    expect(p2.left, greaterThan(n2.right));
  });

  // ── area-wide ───────────────────────────────────────────────────────────

  testWidgets('TEAM-ALL-001/002 the Requests leaf shows with hr.leave.read, '
      'hidden without', (tester) async {
    final h = await pumpRequests(tester);
    expect(_inSidebar('Requests'), findsOneWidget);
    final s = requestsServer();
    answerAuthz(s.server, const ['hr.attendance.read']);
    await pumpRequests(tester, s: s);
    expect(_inSidebar('Requests'), findsNothing);
    expect(h.location.path, '/staff/requests');
  });

  testWidgets('TEAM-ALL-008 Refresh asks again what the page shows', (
    tester,
  ) async {
    final s = requestsServer();
    final h = await pumpRequests(tester, s: s);
    final lists = gets(h);
    final people = gets(h, employeesT);
    await pageRefresh(h);
    expect(gets(h), lists + 1);
    expect(gets(h, employeesT), greaterThan(people));
  });

  testWidgets('TEAM-ALL-009 back to the app after 30 s reads again; sooner '
      'does not', (tester) async {
    final h = await pumpRequests(tester);
    final before = gets(h);
    void resume() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    h.server.clock.advance(const Duration(seconds: 10));
    resume();
    await h.settle();
    expect(gets(h), before);
    h.server.clock.advance(const Duration(seconds: 30));
    resume();
    await h.settle();
    expect(gets(h), before + 1);
  });

  testWidgets('TEAM-ALL-010/022 a failed refresh keeps the rows and says so '
      'once', (tester) async {
    final s = requestsServer();
    final h = await pumpRequests(tester, s: s);
    s.server.fail(
      'GET',
      listT,
      MockResponse.error(429, 'Too many requests'),
      times: null,
    );
    await pageRefresh(h);
    expect(rowOf(_youssef), findsOneWidget);
    expect(pageText(h.t('staff.requestsLoadError')), findsNothing);
    await h.expectToast(h.t('errors.tooManyRequests'));
  });

  testWidgets('TEAM-ALL-013 Arabic: Latin digits in the dates and times', (
    tester,
  ) async {
    await pumpRequests(tester, locale: 'ar', dark: true);
    final meta = tester
        .widgetList<Text>(inRow(_youssef, find.byType(Text)))
        .map((w) => w.data ?? '')
        .firstWhere((s) => s.contains(_youssef));
    expect(meta, contains('08:30'));
    expect(RegExp('[٠-٩]').hasMatch(meta), isFalse);
  });

  testWidgets('TEAM-ALL-018 the top bar\'s branch narrows the list', (
    tester,
  ) async {
    final h = await pumpRequests(tester);
    await h.tap(find.text('All branches'));
    await h.tap(find.text('Zamalek').hitTestable());
    expect(lastQuery(h)['branch_id'], [SeedIds.zamalek]);
    for (final r in _shown(tester)) {
      final e = h.db!['employees'].find(r.employeeId)!;
      expect(e['branch_ids'], contains(SeedIds.zamalek));
    }
  });

  testWidgets('TEAM-ALL-021 filters live in the address; leaving keeps them; '
      ' Escape closes a dialog sending nothing', (tester) async {
    final h = await pumpRequests(tester);
    await pickStatus(h, 'Approved');
    expect(h.location.queryParameters['status'], 'approved');
    await cancelIn(h, 'Family visit in Tanta');
    expect(find.byType(DashSurface), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await h.settle();
    expect(find.byType(DashSurface), findsNothing);
    expect(patches(h), 0);
    await h.go('/staff/schedule');
    await h.go('/staff/requests');
    expect(_shown(tester).map((r) => r.status).toSet(), {'approved'});
  });

  testWidgets('TEAM-ALL-023 the list read: a 403 once, a 500 twice, a 429 '
      'four times', (tester) async {
    Future<int> asks(MockResponse answer) async {
      final s = requestsServer();
      s.server.fail('GET', listT, answer, times: null);
      final c = ProviderContainer(
        retry: webRetry,
        overrides: [
          transportProvider.overrideWithValue(s.server),
          orgIdProvider.overrideWithValue(SeedIds.sabahOrg),
        ],
      );
      final sub = c.listen(
        requestsListProvider((
          branchId: null,
          status: 'approved',
          kind: null,
          from: null,
          to: null,
        )),
        (_, _) {},
      );
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      sub.close();
      c.dispose();
      return s.server.callsTo(listT).length;
    }

    expect(await asks(MockResponse.denied('hr.leave.read')), 1);
    expect(await asks(MockResponse.error(500, 'boom')), 2);
    expect(await asks(MockResponse.error(429, 'Slow down')), 4);
  });

  testWidgets('TEAM-REQ-001 refusal: New request only with hr.leave.create', (
    tester,
  ) async {
    final h = await pumpRequests(tester, persona: Persona.manager);
    expect(rowCount(), greaterThan(0));
    expect(pageText('New request'), findsNothing);
    expect(inPage(find.bySemanticsLabel('Refresh')), findsOneWidget);
    expect(h.server.callsTo('/staff/requests', method: 'POST'), isEmpty);
  });

}

String _d(DashHarness h, String iso) =>
    h.container.read(formatProvider).fmtDate(iso);
