// Fast mode's page of categories: an item whose category is gone is still
// sold, from a box of its own.
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_order/src/sell_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

MenuItemView _item(String name, String? category) => MenuItemView(
  kind: 'item',
  id: name,
  name: name,
  categoryId: category,
  basePriceMinor: 4500,
  isActive: true,
  allowedAddonIds: const [],
  sizes: const [],
  addonSlots: const [],
  optionalFields: const [],
  recipes: const [],
  recipeSteps: const [],
);

CategoryView _category(String id) => CategoryView(
  id: id,
  name: id,
  isActive: true,
  displayOrder: 0,
  imageSource: 'none',
);

/// A till with nothing in the cart, holding this menu.
class _Till implements MadarBridge {
  _Till(this.categories, this.items);

  final List<CategoryView> categories;
  final List<MenuItemView> items;

  @override
  dynamic noSuchMethod(Invocation i) {
    final can = fakeCanInvocation(i, () => currentSession()?.role);
    if (can != null) return can;
    final row = fakeCategoryRowInvocation(i, () => categories);
    if (row != null) return row;
    switch (i.memberName) {
      case #listCategories:
        return Future<List<CategoryView>>.value(categories);
      case #listMenuItems:
        return Future<List<MenuItemView>>.value(items);
      case #categoryStyle:
        return const CatStyleView(
          icon: 'cafe',
          bgTop: '#8B5A2B',
          bgBottom: '#8B5A2B',
          iconColor: '#8B5A2B',
          accent: '#8B5A2B',
        );
      case #categoryArt:
        return null;
      case #tr || #trChecked:
        return coreWord(
          (i.namedArguments[#key] ?? i.positionalArguments.firstOrNull)
              as String,
        );
      case #isRtl || #isRealtimeSubscribed || #canRecordStaffDrink:
        return false;
      case #locale:
        return 'en';
      case #appRoute:
        return AppRoute.order;
      case #clockSkewMinutes:
        return 0;
      case #formatTime:
        return '19:00';
      case #currentSession:
        return const SessionSnapshot(
          userId: 'u',
          displayName: 'S',
          role: 'teller',
          currencyCode: 'EGP',
          taxRate: 0,
          taxInclusive: false,
          serviceChargeRate: 0,
          serviceChargeTaxable: false,
          requireTableForOrders: false,
          online: true,
          permissionsLoaded: true,
        );
      case #currentTill || #refreshTill:
        return Future<TillView?>.value();
      case #deviceConfig:
        return const DeviceConfigView(reconfiguring: false, configured: true);
      case #decideDraftAct || #decideTicketVoid:
        return const ActDecisionView(outcome: 'allow', reason: '');
      case #listDrafts:
        return Future<List<DraftView>>.value([]);
      case #listOpenTickets:
        return Future<List<TicketView>>.value([]);
      case #floorLayout:
        return Future<FloorLayoutView>.value(
          const FloorLayoutView(sections: [], tables: []),
        );
      case #listTransferQueue:
        return Future<List<TransferQueueView>>.value([]);
      case #listArrivals:
        return Future<List<BookingView>>.value([]);
      case #orderFlowSettings:
        return const FlowSettings(
          enabled: false,
          receiptQr: false,
          lateAfterMinutes: 10,
          undoToastSeconds: 6,
        );
      case #orderFlowUnits || #orderFlowOpenOfTicket:
        return const <FlowUnitView>[];
      case #cartRewardLines || #ticketRewardLines:
        return const <RewardLineInput>[];
      case #rewardRedemptions:
        return const <CheckoutRedemption>[];
      case #canWaiveServiceCharge || #loyaltyAwardWindowOpen:
        return false;
      case #cartLines:
        return Future<List<CartLineView>>.value([]);
      case #cartMeta:
        return Future<CartMeta>.value(const CartMeta(name: ''));
      case #cartNote || #cartKitchenNote || #cartDiscountId:
        return Future<String?>.value();
      case #cartTotals:
        return Future<CartTotals>.value(
          const CartTotals(
            itemCount: 0,
            subtotalMinor: 0,
            discountMinor: 0,
            taxMinor: 0,
            serviceChargeMinor: 0,
            totalMinor: 0,
          ),
        );
      case #cartBillSoFarMinor:
        return Future<int>.value(0);
      case #refreshConnectivity:
        return Future<bool>.value(true);
      case #refreshFloor || #refreshCatalog:
        return Future<void>.value();
      case #listTillOrders:
        return Future<List<OrderSummaryView>>.value([]);
      case #listDiscounts:
        return Future<List<DiscountView>>.value([]);
      case #tillStats || #tillStatsChecked:
        return Future<TillStatsView>.value(
          const TillStatsView(salesMinor: 0, orderCount: 0),
        );
      case #syncStatus:
        return SyncStatusView(
          repairedTypes: const [],
          catalogFreshness: const FreshnessView(state: 'fresh'),
          blockedClose: false,
          pendingOutbox: 0,
          deadOutbox: 0,
          blocked: 0,
          freshness: const FreshnessView(state: 'fresh'),
          online: true,
          authPaused: false,
          phase: 'idle',
          assets: AssetSyncView(
            needed: 0,
            missing: 0,
            downloading: false,
            bytesDone: BigInt.zero,
            bytesTotal: BigInt.zero,
          ),
        );
    }
    return fakeRecipeInvocation(i, items) ?? fakeConnectionInvocation(i);
  }
}

/// A new till: no menu yet, and each fetch waits for the test's answer.
class _NewTill extends _Till {
  _NewTill({this.arabic = false}) : super([], []);

  final bool arabic;
  final List<Completer<void>> fetches = [];

  @override
  dynamic noSuchMethod(Invocation i) {
    switch (i.memberName) {
      case #tr || #trChecked:
        final key = i.namedArguments[#key] ?? i.positionalArguments.first;
        return coreWord(key as String, arabic: arabic);
      case #isRtl:
        return arabic;
      case #locale:
        return arabic ? 'ar' : 'en';
      case #humanMessage:
        return coreWord('err.needs_connection', arabic: arabic);
      case #refreshCatalog:
        fetches.add(Completer<void>());
        return fetches.last.future;
    }
    return super.noSuchMethod(i);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// The Sell screen of a tablet, tall enough to show a whole small menu.
Future<void> _open(
  WidgetTester tester,
  SellLayout layout,
  List<String> categories,
  Map<String, String?> menu,
) async {
  final till = _Till(
    [for (final c in categories) _category(c)],
    [for (final e in menu.entries) _item(e.key, e.value)],
  );
  await _mount(tester, till, layout: layout);
}

Set<String> _tiles(WidgetTester tester) => {
  for (final t in tester.widgetList<SellTile>(find.byType(SellTile)))
    t.item.name,
};

/// The Sell screen of [till].
Future<void> _mount(
  WidgetTester tester,
  _Till till, {
  SellLayout layout = SellLayout.standard,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1194, 1600);
  addTearDown(tester.view.reset);
  final c = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(till),
      sellLayoutProvider.overrideWith(
        () => SellLayoutNotifier(initial: layout),
      ),
    ],
  );
  addTearDown(c.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        theme: MadarTheme.light(),
        home: const TakeawaySellScreen(),
      ),
    ),
  );
  await _settle(tester);
}

/// Every item a cashier reaches by tapping, without typing a search: what is
/// on show, then what each category box opens.
Future<Set<String>> _reachedByTapping(WidgetTester tester) async {
  final seen = _tiles(tester);
  final boxes = find.byWidgetPredicate(
    (w) =>
        '${w.key}'.contains('category-box-') ||
        '${w.key}'.contains('combined-box-'),
  );
  for (var i = 0; i < boxes.evaluate().length; i++) {
    await tester.tap(boxes.at(i));
    await _settle(tester);
    seen.addAll(_tiles(tester));
    await tester.tap(find.byKey(const ValueKey('category-back')));
    await _settle(tester);
  }
  return seen;
}

/// Two coffees in a live category, and the drink of one the owner deleted.
const _menu = {'Americano': 'Hot', 'Latte': 'Hot', 'Pumpkin latte': 'deleted'};

void main() {
  testWidgets('Standard still sells the item', (tester) async {
    await _open(tester, SellLayout.standard, ['Hot'], _menu);
    expect(await _reachedByTapping(tester), _menu.keys.toSet());
    expect(find.text(coreWord('sell.other_items')), findsOneWidget);
  });

  testWidgets('Fast mode sells the items of a live category', (tester) async {
    await _open(
      tester,
      SellLayout.fast,
      ['Hot'],
      {'Americano': 'Hot', 'Latte': 'Hot'},
    );
    expect(await _reachedByTapping(tester), {'Americano', 'Latte'});
  });

  testWidgets('Fast mode still sells the item of a deleted category', (
    tester,
  ) async {
    await _open(tester, SellLayout.fast, ['Hot'], _menu);
    expect(
      await _reachedByTapping(tester),
      _menu.keys.toSet(),
      reason: 'the owner was told it stays on the menu',
    );
  });

  testWidgets('Fast mode does not call a menu without categories empty', (
    tester,
  ) async {
    await _open(tester, SellLayout.fast, [], {'Tea': null, 'Coffee': null});
    expect(
      find.text(coreWord('order.empty_desc')),
      findsNothing,
      reason: 'the menu is on the till: two items, both on sale',
    );
    expect(await _reachedByTapping(tester), {'Tea', 'Coffee'});
  });

  for (final (arabic, layout) in [
    (false, SellLayout.standard),
    (true, SellLayout.fast),
  ]) {
    testWidgets('Sync menu shows it is working, once, and a failure stays '
        'until the next press (${arabic ? 'ar' : 'en'})', (tester) async {
      final till = _NewTill(arabic: arabic);
      String w(String key) => coreWord(key, arabic: arabic);
      await _mount(tester, till, layout: layout);
      // The till's own first try fails: it says so without being asked.
      till.fetches.last.completeError(const MadarError.offline(detail: 'x'));
      await _settle(tester);
      expect(find.text(w('err.needs_connection')), findsOneWidget);
      final before = till.fetches.length;
      await tester.tap(find.text(w('order.sync_menu')));
      await _settle(tester);
      // Working: said on the button, the old message gone, no second fetch.
      expect(till.fetches, hasLength(before + 1));
      expect(tester.widget<MadarButton>(_sync(w)).loading, isTrue);
      expect(find.text(w('err.needs_connection')), findsNothing);
      await tester.tap(_sync(w), warnIfMissed: false);
      await _settle(tester);
      expect(till.fetches, hasLength(before + 1));
      till.fetches.last.completeError(const MadarError.offline(detail: 'x'));
      await _settle(tester);
      await tester.pump(const Duration(seconds: 30));
      expect(
        find.text(w('err.needs_connection')),
        findsOneWidget,
        reason: 'it stays',
      );
      // The next press brings the menu.
      await tester.tap(find.text(w('order.sync_menu')));
      await _settle(tester);
      till.categories.add(_category('Hot'));
      till.items.add(_item('Latte', 'Hot'));
      till.fetches.last.complete();
      await _settle(tester);
      expect(find.text(w('err.needs_connection')), findsNothing);
      expect(find.text(w('order.empty_desc')), findsNothing);
      // The "synced" toast leaves on its own clock.
      await tester.pump(const Duration(seconds: 5));
    });
  }
}

/// The empty menu's button, working (its words are a spinner then) or not.
Finder _sync(String Function(String) w) => find.byWidgetPredicate(
  (x) => x is MadarButton && x.label == w('order.sync_menu'),
);
