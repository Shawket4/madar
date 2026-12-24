// Today's refusals, per persona and per server answer: who reaches the page
// (the nav leaf and the page gate are the shell's), what a module-less or
// org-less person sees, and how a 403 from the server reads on the page.
import 'package:dashboard_api/dashboard_api.dart'
    show ApiException, ApiRequest, LowStockRow;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_inventory/src/today/today_page.dart';
import 'package:dashboard_inventory/src/today/today_parts.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import 'support.dart';

final MockResponse _notHere = MockResponse.forbidden(
  'Not assigned to this branch',
);

Finder inside<T>(Finder matching) =>
    find.descendant(of: find.byType(T), matching: matching);

void main() {
  testWidgets(
    'INV-ALL-006 (divergence) limited (no inventory.read): Restricted, no reads',
    (tester) async {
      final h = await pumpToday(tester, persona: Persona.limited);
      expect(find.byType(TodayPage), findsNothing);
      expect(find.byType(DashStatCard), findsNothing);
      for (final r in [orgValuation, orgLow, orgOrders, catalogRoute]) {
        expect(h.server.callsTo(r), isEmpty, reason: r);
      }
      expect(find.byType(Restricted), findsOneWidget);
    },
  );

  testWidgets('INV-ALL-005 dawamOnly: not part of this business\'s plan', (
    tester,
  ) async {
    final h = await pumpToday(tester, persona: Persona.dawamOnly);
    expect(find.byType(TodayPage), findsNothing);
    expect(find.text("Not part of this business's plan"), findsOneWidget);
    expect(
      find.text(
        'Madar POS is switched off for this business. Ask Madar to switch it on.',
      ),
      findsOneWidget,
    );
    expect(h.server.callsTo(orgLow), isEmpty);
  });

  testWidgets('INV-ALL-009 platform with no org: pick an organization', (
    tester,
  ) async {
    await pumpToday(tester, persona: Persona.platform);
    expect(
      find.text('Select an organization to manage inventory'),
      findsOneWidget,
    );
    final empty = tester.widget<DashEmptyState>(find.byType(DashEmptyState));
    expect(empty.icon, 'boxes');
  });

  testWidgets('platform in Sabah: the whole page', (tester) async {
    final h = await pumpToday(
      tester,
      persona: Persona.platform,
      prefs: sabahPicked(),
    );
    expect(find.byType(TodayPage), findsOneWidget);
    expect(kpi(tester, 'Low stock').value, 9);
    expect(
      h.server.callsTo(orgLow).last.path,
      '/reports/orgs/${SeedIds.sabahOrg}/low-stock',
    );
  });

  testWidgets('manager of one branch: Today opens at it, never the org '
      'roll-ups', (tester) async {
    final h = await pumpToday(tester, persona: Persona.manager);
    expect(find.byType(TodayPage), findsOneWidget);
    expect(h.server.callsTo(orgLow), isEmpty);
    expect(
      h.server.callsTo(branchLow).last.path,
      '/reports/branches/${SeedIds.zamalek}/low-stock',
    );
    expect(kpi(tester, 'Low stock').value, 5);
    expect(byKey('today-reorder'), findsOneWidget);
  });

  testWidgets('a branch the server refuses: the server\'s words', (
    tester,
  ) async {
    final s = todayServer(persona: Persona.manager);
    for (final r in [branchValuation, branchLow, stockRoute, wasteRoute]) {
      s.server.fail('GET', r, _notHere, times: null);
    }
    final h = await pumpToday(
      tester,
      persona: Persona.manager,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    // The low-stock table shows the refusal itself (INV-ALL-018).
    expect(
      inside<DashDataTable<LowStockRow>>(find.text(h.refusalWords(_notHere))),
      findsOneWidget,
    );
    // The waste list names only what failed (INV-ALL-026).
    expect(
      inside<TodayWasteSection>(find.text("Couldn't load today's waste")),
      findsOneWidget,
    );
    expect(
      inside<TodayWasteSection>(find.text(h.refusalWords(_notHere))),
      findsNothing,
    );
    // The KPIs read as zero, never as an error (INV-TOD-037).
    expect(kpi(tester, 'Low stock').value, 0);
    expect(kpi(tester, 'Stock value').value, 0);
    expect(kpi(tester, 'Counts due').value, 0);
    // Deliveries come from the org's orders: still there (the manager's
    // two at Zamalek).
    expect(kpi(tester, 'Deliveries').value, 2);
    expect(h.server.callsTo(branchLow).last.status, 403);
  });

  testWidgets('manager: another branch is refused by the server', (
    tester,
  ) async {
    final s = todayServer(persona: Persona.manager);
    await expectLater(
      s.server.send(
        ApiRequest(
          method: 'GET',
          path: '/reports/branches/${SeedIds.maadi}/low-stock',
        ),
      ),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 403)
            .having(
              (e) => e.message,
              'message',
              MockServer.toApiException(_notHere).message,
            ),
      ),
    );
  });

  testWidgets('no purchasing.orders.read: deliveries fail alone', (
    tester,
  ) async {
    final s = todayServer();
    s.server.fail(
      'GET',
      orgOrders,
      MockResponse.denied('purchasing.orders.read'),
      times: null,
    );
    await pumpToday(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    expect(
      inside<TodayArrivingSection>(find.text("Couldn't load deliveries")),
      findsOneWidget,
    );
    expect(inside<TodayArrivingSection>(find.text('Retry')), findsOneWidget);
    expect(kpi(tester, 'Deliveries').value, 0);
    expect(kpi(tester, 'Low stock').value, 5);
  });

  testWidgets('no inventory.waste.read: today\'s waste fails alone', (
    tester,
  ) async {
    final s = todayServer();
    s.server.fail(
      'GET',
      wasteRoute,
      MockResponse.denied('inventory.waste.read'),
      times: null,
    );
    await pumpToday(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    expect(
      inside<TodayWasteSection>(find.text("Couldn't load today's waste")),
      findsOneWidget,
    );
    // Log waste stays offered: the server decides (INV-TOD-033).
    expect(
      tester.widget<DashButton>(byKey('today-log-waste')).onPressed,
      isNotNull,
    );
  });

  testWidgets('who may record waste but not see it has the button, and is told '
      'nothing about today\'s waste', (tester) async {
    final s = todayServer();
    grantWithout(s.server, Persona.owner, {'inventory.waste.read'});
    final h = await pumpToday(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
    );
    expect(byKey('today-log-waste'), findsOneWidget);
    expect(h.server.callsTo(wasteRoute), isEmpty);
    expect(find.text('No waste logged today'), findsNothing);
  });

  testWidgets('a 403 on low stock in Arabic: the server\'s words, Arabic UI', (
    tester,
  ) async {
    final s = todayServer();
    s.server.fail(
      'GET',
      branchLow,
      MockResponse.denied('inventory.read'),
      times: null,
    );
    final h = await pumpToday(
      tester,
      server: s.server,
      db: s.db,
      branch: SeedIds.zamalek,
      locale: 'ar',
    );
    expect(
      inside<DashDataTable<LowStockRow>>(find.text('تعذّر التحميل')),
      findsOneWidget,
    );
    expect(
      inside<DashDataTable<LowStockRow>>(
        find.text(h.refusalWords(MockResponse.denied('inventory.read'))),
      ),
      findsOneWidget,
    );
    expect(
      inside<DashDataTable<LowStockRow>>(find.text('إعادة المحاولة')),
      findsOneWidget,
    );
    expect(kpi(tester, 'مخزون منخفض').value, 0);
  });
}
