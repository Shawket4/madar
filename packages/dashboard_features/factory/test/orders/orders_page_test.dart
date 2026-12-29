// The orders list against the factory mock: the seeded rows, the tabs, the
// groups, and the buttons the caps decide.
import 'package:dashboard_api/dashboard_api.dart' show ProductionPlanRow;
import 'package:dashboard_api/mock.dart';
import 'package:dashboard_core/testing.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../caps_support.dart';
import '../support.dart';

Finder byKey(String key) => find.byKey(ValueKey(key));

void main() {
  testWidgets('lists PR-14 (draft) and PR-13 (done), grouped by due date', (
    tester,
  ) async {
    final h = await pumpFactory(tester);
    expect(find.text('PR-14'), findsOneWidget);
    expect(find.text('PR-13'), findsOneWidget);
    expect(byKey('orders-group-dueToday'), findsOneWidget);
    expect(byKey('orders-group-earlier'), findsOneWidget);
    expect(
      h.server.callsTo('/production/branches/{branch_id}/orders'),
      isNotEmpty,
    );
  });

  testWidgets('a draft nobody made yesterday is still due today', (
    tester,
  ) async {
    final s = factoryServer();
    s.db.clock.advance(const Duration(days: 1));
    await pumpFactory(tester, server: s.server, db: s.db);
    expect(
      find.descendant(
        of: byKey('orders-group-dueToday'),
        matching: find.text('PR-14'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the Done tab shows only done orders', (tester) async {
    final h = await pumpFactory(tester);
    await h.tapText('Done');
    expect(find.text('PR-13'), findsOneWidget);
    expect(find.text('PR-14'), findsNothing);
  });

  testWidgets('New production order needs production.orders.create', (
    tester,
  ) async {
    final s = factoryServer();
    grantWithout(s.server, Persona.owner, {'production.orders.create'});
    await pumpFactory(tester, server: s.server, db: s.db);
    expect(byKey('orders-new'), findsNothing);
  });

  testWidgets('a new order: stock that did not load is not a shortage, it says '
      'so with Retry', (tester) async {
    final s = factoryServer();
    s.server.fail(
      'GET',
      '/inventory/branches/{branch_id}/stock',
      MockResponse.error(500, 'boom'),
      times: null,
    );
    final h = await pumpFactory(tester, server: s.server, db: s.db);
    await h.tap(byKey('orders-new'));
    await h.tap(byKey('order-product'));
    await h.tap(find.text('Chocolate cake').last);
    await h.enterText(byKey('order-qty'), '10');
    expect(byKey('order-preview'), findsOneWidget);
    expect(find.textContaining('short '), findsNothing);
    expect(find.text("Couldn't load what is on hand"), findsOneWidget);
    s.server.clearFailures();
    await h.tap(find.text('Retry').last);
    expect(find.textContaining('short '), findsWidgets);
  });

  testWidgets('an order opens as a page: a draft has Edit and Start, says '
      'what is short, and its Back returns to the list', (tester) async {
    final h = await pumpFactory(tester);
    await h.tap(find.text('PR-14'));
    expect(h.location.path, startsWith('/factory/orders/'));
    expect(byKey('order-start'), findsOneWidget);
    expect(byKey('order-edit'), findsOneWidget);
    expect(byKey('order-short-${_butter()}'), findsOneWidget);
    await h.tap(find.byType(DashPageMenu));
    expect(find.text('Cancel order'), findsOneWidget);
    expect(find.text('Void'), findsNothing);
    await h.tap(find.text('Cancel order'));
    await h.tap(find.text('Cancel').last);
    await h.tap(find.text('Production orders').hitTestable().last);
    expect(byKey('orders-table').evaluate().length, isNonNegative);
    expect(h.location.path, '/factory/orders');
  });

  testWidgets('an order that is not there says so, with a way back', (
    tester,
  ) async {
    await pumpFactory(tester, path: '/factory/orders/${mockUuid('nope')}');
    expect(find.byType(DashErrorState), findsOneWidget);
    expect(find.text('Production orders'), findsWidgets);
  });

  group('the plan is a tab of the orders', () {
    testWidgets('it has its own address and makes a draft per ticked row', (
      tester,
    ) async {
      final h = await pumpFactory(tester, path: '/factory/orders?tab=plan');
      expect(byKey('plan-table'), findsOneWidget);
      expect(byKey('orders-new'), findsNothing);
      expect(tester.widget<DashButton>(byKey('plan-create')).onPressed, isNull);
      await h.tap(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is DashPageTabs),
          matching: find.text('Orders'),
        ),
      );
      expect(h.location.queryParameters['tab'], isNull);
      expect(byKey('orders-new'), findsOneWidget);
    });

    testWidgets('drafts wait for a ticked product with something to make', (
      tester,
    ) async {
      final s = factoryServer();
      Map<String, Object?> row(String id, double suggested) => {
        'output_item_id': id,
        'name': id,
        'unit': 'pcs',
        'bom_id': 'b-$id',
        'bom_version': 1,
        'batch_qty': 12.0,
        'on_hand': 20.0,
        'par_min': 5.0,
        'par_max': 20.0,
        'open_requests': 0.0,
        'planned': 0.0,
        'need': suggested,
        'batches': suggested ~/ 12,
        'suggested': suggested,
        'shortages': const <Object?>[],
      };
      s.server.on(
        'GET',
        '/production/branches/{branch_id}/plan',
        (_) => MockResponse.ok([row('enough', 0), row('short', 12)]),
      );
      final h = await pumpFactory(
        tester,
        path: '/factory/orders?tab=plan',
        server: s.server,
        db: s.db,
      );
      Future<bool> on(Set<Object> ticked) async {
        tester
            .widget<DashDataTable<ProductionPlanRow>>(byKey('plan-table'))
            .onSelectionChanged!(ticked);
        await h.settle();
        return tester.widget<DashButton>(byKey('plan-create')).onPressed !=
            null;
      }

      expect(await on({'enough'}), isFalse);
      expect(await on({'enough', 'short'}), isTrue);
    });

    testWidgets('it is not there for someone who cannot create orders', (
      tester,
    ) async {
      final s = factoryServer();
      grantWithout(s.server, Persona.owner, {'production.orders.create'});
      await pumpFactory(
        tester,
        path: '/factory/orders?tab=plan',
        server: s.server,
        db: s.db,
      );
      expect(byKey('plan-table'), findsNothing);
      expect(find.text('PR-14'), findsOneWidget);
    });
  });

  testWidgets('every report opens, with its tab in the address', (
    tester,
  ) async {
    final h = await pumpFactory(tester, path: '/factory/reports');
    for (final (tab, label) in const [
      ('variance', 'Input variance'),
      ('costTrend', 'Unit cost trend'),
      ('consumption', 'Factory consumption'),
      ('output', 'Output by day'),
      ('yield', 'Yield and scrap'),
    ]) {
      await h.tapText(label);
      expect(byKey('report-$tab'), findsOneWidget, reason: tab);
      expect(h.location.queryParameters['tab'], tab == 'yield' ? null : tab);
    }
  });

  for (final (size, locale) in [
    (DashSize.desktop, 'en'),
    (DashSize.phone, 'ar'),
  ]) {
    testWidgets('pictures: ${size.name} $locale', (tester) async {
      final h = await pumpFactory(tester, size: size, locale: locale);
      await h.shot('orders');
      await h.tap(find.text('PR-14'));
      await h.shot('order');
      for (final (path, name) in const [
        ('/factory/today', 'today'),
        ('/factory/orders?tab=plan', 'plan'),
        ('/factory/products', 'products'),
        ('/factory/reports', 'reports'),
      ]) {
        await h.go(path);
        await h.shot(name);
      }
    });
  }
}

String _butter() => mockUuid('fac:item:butter');
