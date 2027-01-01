// The Sell flow's safety rails — the P0s of the selling-flow audit.
//
// A double tap must never park one order twice or fire one round twice, and a
// failed edit must never cost the teller the line they were editing. Each
// test drives the real OrderNotifier over a fake bridge whose slow calls wait
// on completers the test releases.

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_order/feature_order.dart';
import 'package:feature_order/src/item_detail_sheet.dart';
import 'package:feature_order/src/order_providers.dart' show followCartLine;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _session = SessionSnapshot(
  userId: 'u1',
  displayName: 'Sara',
  role: 'teller',
  currencyCode: 'EGP',
  taxRate: 0,
  taxInclusive: true,
  serviceChargeRate: 0,
  serviceChargeTaxable: false,
  requireTableForOrders: false,
  online: true,
  permissionsLoaded: true,
);

const _waiterSession = SessionSnapshot(
  userId: 'u2',
  displayName: 'Waleed',
  role: 'waiter',
  currencyCode: 'EGP',
  taxRate: 0,
  taxInclusive: true,
  serviceChargeRate: 0,
  serviceChargeTaxable: false,
  requireTableForOrders: false,
  online: true,
  permissionsLoaded: true,
);

const _latte = CartLineView(
  dealCutMinor: 0,
  kind: 'item',
  parts: [],
  key: 'latte|Large|oat:1||',
  itemId: 'latte',
  name: 'Latte',
  sizeLabel: 'Large',
  addons: [],
  optionals: [],
  unitPriceMinor: 6000,
  qty: 1,
  lineTotalMinor: 6000,
);

/// [_latte] counted [qty] times, going its own [way] (`#in`, `#out`) or not.
CartLineView _latteAs(int qty, {String way = ''}) => CartLineView(
  dealCutMinor: 0,
  kind: 'item',
  parts: const [],
  key: '${_latte.key}$way',
  itemId: 'latte',
  name: 'Latte',
  sizeLabel: 'Large',
  addons: const [],
  optionals: const [],
  unitPriceMinor: 6000,
  qty: qty,
  lineTotalMinor: 6000 * qty,
);

const _totals = CartTotals(
  itemCount: 1,
  subtotalMinor: 6000,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  totalMinor: 6000,
);

const _draft = DraftView(
  id: 'd-1',
  name: 'Omar',
  itemCount: 1,
  totalMinor: 3000,
  createdAt: '2026-09-13T09:00:00Z',
  lockedByOther: false,
  byOther: false,
);

const _item = MenuItemView(
  kind: 'item',
  id: 'latte',
  name: 'Latte',
  basePriceMinor: 5000,
  isActive: true,
  allowedAddonIds: [],
  sizes: [],
  addonSlots: [],
  optionalFields: [],
  recipes: [],
  recipeSteps: [],
);

class _Fake implements MadarBridge {
  List<CartLineView> lines = [_latte];
  CartMeta meta = const CartMeta(name: '');

  /// The meta the parked order took with it.
  CartMeta parked = const CartMeta(name: '');

  final Completer<bool> holdGate = Completer<bool>();
  final Completer<DraftSwitchView> switchGate = Completer<DraftSwitchView>();
  final Completer<TicketFiredView> fireGate = Completer<TicketFiredView>();

  int holds = 0;
  int switches = 0;

  /// What the core answers for a queue act on a held order.
  ActDecisionView decision = const ActDecisionView(
    outcome: 'allow',
    reason: '',
  );

  /// The approval the last switch carried.
  ApprovalView? switchedWith;
  int discards = 0;
  ApprovalView? discardedWith;
  int fires = 0;
  int fired = 0;

  /// Rounds fired when the core was asked for the kitchen's papers.
  final List<int> papersAskedAfter = [];
  int removes = 0;
  int adds = 0;
  int draftReads = 0;
  int clears = 0;

  /// The line and the count the last edit was saved to.
  (String, int)? replaced;

  /// The edit the core refuses (an item gone from the menu).
  bool refuseReplace = false;

  /// Who is signed in: a teller holds a till, a waiter does not.
  bool waiter = false;

  /// How many times the till was reconciled with the server.
  int reconciles = 0;

  /// The shop has a main device.
  bool hub = false;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #hubStatus) {
      return HubStatusView(isOn: hub, here: false, ready: hub, problem: '');
    }
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #tr) return coreWord(a[#key] as String);
    if (name == #locale) return 'en';
    if (name == #humanMessage) return 'refused';
    if (name == #currentSession) return waiter ? _waiterSession : _session;
    if (name == #refreshTill) {
      reconciles += 1;
      return Future<TillView?>.value();
    }
    if (name == #appRoute) return AppRoute.order;
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #cartLines) return Future<List<CartLineView>>.value(lines);
    if (name == #cartTotals) return Future<CartTotals>.value(_totals);
    if (name == #cartMeta) return Future<CartMeta>.value(meta);
    if (name == #cartSetMeta) {
      meta = a[#meta]! as CartMeta;
      return Future<void>.value();
    }
    // A cart's customer changes through the core's one call (a1-customer).
    if (name == #cartSetCustomer) {
      meta = fakeCartWithCustomer(
        meta,
        a[#customerId] as String?,
        a[#customerName] as String?,
      );
      return Future<CartMeta>.value(meta);
    }
    if (name == #decideDraftAct) return decision;
    if (name == #discardDraft) {
      discards += 1;
      discardedWith = a[#approval] as ApprovalView?;
      return Future<void>.value();
    }
    if (name == #listDrafts) {
      draftReads += 1;
      return Future<List<DraftView>>.value(const [_draft]);
    }
    if (name == #cartClear) {
      clears += 1;
      lines = [];
      meta = const CartMeta(name: '');
      return Future<void>.value();
    }
    if (name == #trChecked) return coreWord(a[#key] as String);
    if (name == #floorLayout || name == #listTransferQueue) {
      return Future<Never>.error(
        const MadarError.offline(detail: 'no floor here'),
      );
    }
    if (name == #listArrivals || name == #listOpenTickets) {
      return Future<Never>.error(
        const MadarError.offline(detail: 'no floor here'),
      );
    }
    if (name == #holdCartOnTable) {
      holds += 1;
      return holdGate.future.then((v) {
        lines = [];
        parked = meta;
        meta = const CartMeta(name: '');
        return v;
      });
    }
    if (name == #switchToDraft) {
      switches += 1;
      switchedWith = a[#approval] as ApprovalView?;
      return switchGate.future.then((v) {
        meta = cartMetaWith(parked, name: 'Omar', draftId: 'd-1');
        return v;
      });
    }
    if (name == #fireTicket) {
      fires += 1;
      return fireGate.future.then((v) {
        fired += 1;
        return v;
      });
    }
    if (name == #kitchenPapersPrintHere) return <KitchenPaperView>[];
    if (name == #kitchenPapersToPrint) {
      papersAskedAfter.add(fired);
      return <KitchenPaperView>[];
    }
    if (name == #cartRemove) {
      removes += 1;
      lines = [];
      return Future<List<CartLineView>>.value(lines);
    }
    if (name == #cartRestoreRemoved) {
      lines = [_latte];
      return Future<List<CartLineView>>.value(lines);
    }
    if (name == #cartClearLineModes) {
      return Future<List<CartLineView>>.value(lines);
    }
    if (name == #cartAddConfigured) {
      adds += 1;
      return Future<List<CartLineView>>.value(lines);
    }
    if (name == #cartReplaceConfigured) {
      replaced = (a[#lineKey] as String, a[#qty] as int);
      if (refuseReplace) {
        return Future<Never>.error(
          const MadarError.validation(field: 'item', detail: 'unknown item'),
        );
      }
      return Future<List<CartLineView>>.value(lines);
    }
    if (name == #listItemModifierGroups || name == #previewConfiguredLine) {
      return Future<Never>.error(
        const MadarError.offline(detail: 'catalog unreachable'),
      );
    }
    return null;
  }
}

class _Connectivity extends FixedTillConnection {
  _Connectivity() : super(kOnlineConnection);

  @override
  void reportError(Object error) {}
}

ProviderContainer _container(_Fake bridge) {
  final c = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(bridge),
      tillConnectionProvider.overrideWith(_Connectivity.new),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  // The till comes back online: one reconcile for a teller (a dashboard
  // force-close is found), none for a waiter, who holds no till.
  for (final (who, isWaiter, expected) in [
    ('a teller', false, 1),
    ('a waiter', true, 0),
  ]) {
    test('a reconnect reconciles the till once for $who: $expected', () async {
      final bridge = _Fake()..waiter = isWaiter;
      final c = _container(bridge)..read(orderProvider);
      final before = bridge.reconciles;
      (c.read(tillConnectionProvider.notifier) as FixedTillConnection).set(
        kOnlineConnection.copyWith(reconnects: 1),
      );
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(bridge.reconciles - before, expected);
    });
  }

  // The cart's meta as this screen holds it can be stale (a reload raced, a
  // sign-in kept the old carts) or never loaded. A meta edit applies to what
  // the CORE holds, so it can never erase the customer, the booking or the
  // order's start the copy does not know about.
  test(
    'a meta edit keeps what the core holds that the copy does not',
    () async {
      final bridge = _Fake();
      final c = _container(bridge);
      final cart = c.read(cartProvider(null).notifier);
      await cart.load();
      bridge.meta = const CartMeta(
        name: '',
        customerId: 'c-9',
        bookingId: 'b-1',
        startedAt: '2026-10-08T09:00:00Z',
      );

      await cart.updateMeta((m) => cartMetaWith(m, name: 'Omar'));

      expect(bridge.meta.name, 'Omar');
      expect(bridge.meta.customerId, 'c-9', reason: 'the customer stays');
      expect(bridge.meta.bookingId, 'b-1', reason: 'the booking stays');
      expect(bridge.meta.startedAt, '2026-10-08T09:00:00Z');
    },
  );

  test('two meta edits at once both land', () async {
    final bridge = _Fake();
    final c = _container(bridge);
    final cart = c.read(cartProvider(null).notifier);
    await cart.load();

    await Future.wait([
      cart.updateMeta((m) => cartMetaWith(m, name: 'Omar')),
      cart.updateMeta((m) => cartMetaWith(m, customerId: 'c-9')),
    ]);

    expect(bridge.meta.name, 'Omar');
    expect(bridge.meta.customerId, 'c-9');
  });

  test('a double tap on Park parks the order once', () async {
    final bridge = _Fake();
    final c = _container(bridge);
    final cart = c.read(cartProvider(null).notifier);
    await cart.load();

    final first = cart.hold();
    final second = cart.hold();
    bridge.holdGate.complete(false);
    await Future.wait([first, second]);

    expect(bridge.holds, 1, reason: 'one park, one draft');
  });

  test('a double tap on a parked chip switches once', () async {
    final bridge = _Fake();
    final c = _container(bridge);
    final order = c.read(orderProvider.notifier);
    await c.read(cartProvider(null).notifier).load();
    await order.loadDrafts();

    final first = order.resumeDraft('d-1', parkInHand: true);
    final second = order.resumeDraft('d-1', parkInHand: true);
    bridge.switchGate.complete(
      const DraftSwitchView(
        lines: [_latte],
        name: 'Omar',
        createdAt: '2026-09-13T09:00:00Z',
        tableTaken: false,
        notices: [],
      ),
    );
    await Future.wait([first, second]);

    expect(bridge.switches, 1);
    expect(bridge.holds, 0, reason: 'the park rides inside the one call');
    expect(c.read(cartProvider(null)).draftId, 'd-1');
    expect(c.read(cartProvider(null)).name, 'Omar');
  });

  // A1 (2026-12-13): the order a resumed cart came from goes back to the
  // strip when the cart empties — and the strip must SHOW it then: it was
  // re-read only at start-up or a manual sync, so the order looked lost.
  test('the last line off a resumed order re-reads the strip and says the '
      'order went back, with no Undo that would restore nothing', () async {
    final bridge = _Fake()..meta = const CartMeta(name: 'Omar', draftId: 'd-1');
    final c = _container(bridge);
    final cart = c.read(cartProvider(null).notifier);
    await cart.load();
    final before = bridge.draftReads;

    await cart.swipeRemove(_latte);

    expect(bridge.draftReads, greaterThan(before), reason: 'strip re-read');
    final toast = c.read(appToastProvider);
    expect(
      toast?.text,
      contains(coreWord('drafts.back_to_parked').replaceAll('{name}', 'Omar')),
    );
    expect(toast?.actionLabel, isNull, reason: 'no Undo into a second copy');
  });

  test('clearing a resumed cart re-reads the strip and says so', () async {
    final bridge = _Fake()..meta = const CartMeta(name: 'Omar', draftId: 'd-1');
    final c = _container(bridge);
    final cart = c.read(cartProvider(null).notifier);
    await cart.load();
    final before = bridge.draftReads;

    await cart.clear();

    expect(bridge.clears, 1);
    expect(bridge.draftReads, greaterThan(before));
    expect(
      c.read(appToastProvider)?.text,
      coreWord('drafts.back_to_parked').replaceAll('{name}', 'Omar'),
    );
  });

  test('a resume tells the teller what moved on the menu', () async {
    final bridge = _Fake();
    final c = _container(bridge);
    final order = c.read(orderProvider.notifier);
    await c.read(cartProvider(null).notifier).load();
    await order.loadDrafts();
    final resumed = order.resumeDraft('d-1', parkInHand: true);
    bridge.switchGate.complete(
      const DraftSwitchView(
        lines: [_latte],
        name: 'Omar',
        createdAt: '2026-09-13T09:00:00Z',
        tableTaken: false,
        notices: ['Prices changed since this order was parked: Latte'],
      ),
    );
    await resumed;
    expect(
      c.read(appToastProvider)?.text,
      'Prices changed since this order was parked: Latte',
    );
  });

  // A1 review N2: "Start an order" for Mona parks Omar's order in hand
  // first — and when that park does not happen, Mona never gets his lines.
  group("Start an order with another customer's order in hand", () {
    const mona = CustomerView(
      id: 'c-mona',
      name: 'Mona',
      pending: false,
      isMember: false,
    );

    Future<WidgetRef> refFor(WidgetTester tester, ProviderContainer c) async {
      late WidgetRef ref;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: Consumer(
            builder: (context, r, _) {
              ref = r;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return ref;
    }

    testWidgets("a park that is refused leaves the order Omar's, and says "
        'why', (tester) async {
      final bridge = _Fake()
        ..meta = const CartMeta(name: 'Omar', customerId: 'c-omar');
      final c = _container(bridge);
      await c.read(cartProvider(null).notifier).load();
      final ref = await refFor(tester, c);

      final started = startOrderFor(ref, mona);
      bridge.holdGate.completeError(
        const MadarError.validation(field: 'cart', detail: 'refused'),
      );
      await started;

      expect(bridge.holds, 1, reason: 'the park was tried');
      expect(bridge.meta.customerId, 'c-omar', reason: 'still his order');
      expect(
        c.read(appToastProvider)?.text,
        coreWord('customers.park_first').replaceAll('{name}', 'Omar'),
      );
    });

    testWidgets("a park that lands starts Mona's order on an empty cart", (
      tester,
    ) async {
      final bridge = _Fake()
        ..meta = const CartMeta(name: 'Omar', customerId: 'c-omar');
      final c = _container(bridge);
      await c.read(cartProvider(null).notifier).load();
      final ref = await refFor(tester, c);

      final started = startOrderFor(ref, mona);
      bridge.meta = const CartMeta(name: '');
      bridge.holdGate.complete(false);
      await started;

      expect(bridge.holds, 1);
      expect(bridge.meta.customerId, 'c-mona');
    });
  });

  group("someone else's parked order", () {
    const reason = "This isn't your sale — a manager must approve.";
    const approval = ApprovalView(
      id: 'ap-1',
      capability: 'orders.void',
      approverId: 'm-1',
      approverName: 'Mona',
    );
    const landed = DraftSwitchView(
      lines: [_latte],
      name: 'Omar',
      createdAt: '2026-09-13T09:00:00Z',
      tableTaken: false,
      notices: [],
    );

    test('resuming it asks nobody and carries no approval', () async {
      // Owner decision 2026-09-19: a held order is shared state on the till,
      // so the core answers "allow" whoever started it — a teller, another
      // teller, or a manager — and the sheet never opens.
      final bridge = _Fake()
        ..decision = const ActDecisionView(outcome: 'allow', reason: '');
      final c = _container(bridge);
      final order = c.read(orderProvider.notifier);
      await order.loadDrafts();
      var asked = false;

      final resumed = order.resumeDraft(
        'd-1',
        askManager: (_) async {
          asked = true;
          return approval;
        },
      );
      bridge.switchGate.complete(landed);
      await resumed;

      expect(asked, isFalse, reason: 'no manager PIN sheet on a resume');
      expect(bridge.switches, 1);
      expect(bridge.switchedWith, isNull, reason: 'nothing to carry');
    });

    test(
      'discarding it waits for a manager, and carries the approval',
      () async {
        final bridge = _Fake()
          ..decision = const ActDecisionView(
            outcome: 'needs_approval',
            reason: reason,
          );
        final c = _container(bridge);
        final order = c.read(orderProvider.notifier);
        await order.loadDrafts();
        final asked = <String>[];

        await order.discardDraft(
          'd-1',
          askManager: (why) async {
            asked.add(why);
            return approval;
          },
        );

        expect(asked, [reason], reason: "the sheet shows the core's reason");
        expect(bridge.discards, 1);
        expect(bridge.discardedWith, approval);
      },
    );

    test('a dismissed manager sheet discards nothing', () async {
      final bridge = _Fake()
        ..decision = const ActDecisionView(
          outcome: 'needs_approval',
          reason: reason,
        );
      final c = _container(bridge);
      final order = c.read(orderProvider.notifier);
      await order.loadDrafts();

      await order.discardDraft('d-1', askManager: (_) async => null);

      expect(bridge.discards, 0);
    });

    test('a refusal moves nothing and asks nobody', () async {
      final bridge = _Fake()
        ..decision = const ActDecisionView(outcome: 'deny', reason: reason);
      final c = _container(bridge);
      final order = c.read(orderProvider.notifier);
      var asked = false;

      await order.resumeDraft(
        'd-1',
        askManager: (_) async {
          asked = true;
          return approval;
        },
      );

      expect(asked, isFalse);
      expect(bridge.switches, 0);
    });
  });

  test('a double tap on Fire fires one round', () async {
    final bridge = _Fake();
    final c = _container(bridge);
    final cart = c.read(cartProvider('t1').notifier);
    await cart.load();

    final first = cart.fireOrAddRound();
    final second = cart.fireOrAddRound();
    bridge.fireGate.complete(
      const TicketFiredView(
        ticketId: 'tk-1',
        queuedOffline: false,
        refused: false,
      ),
    );
    await Future.wait([first, second]);

    expect(bridge.fires, 1);
  });

  test('a round says whether it has gone, never both', () async {
    for (final (waits, refused, hub, word) in [
      (false, false, false, 'waiter.fired'),
      (true, false, false, 'waiter.not_sent'),
      (true, true, false, 'waiter.refused'),
      // With a main device it waits for that, not for the internet.
      (false, false, true, 'waiter.fired'),
      (true, false, true, 'hub.not_sent'),
      (true, true, true, 'waiter.refused'),
    ]) {
      final bridge = _Fake()..hub = hub;
      final c = _container(bridge);
      final cart = c.read(cartProvider('t1').notifier);
      await cart.load();

      bridge.fireGate.complete(
        TicketFiredView(
          ticketId: 'tk-1',
          queuedOffline: waits,
          refused: refused,
        ),
      );
      await cart.fireOrAddRound();

      expect(c.read(appToastProvider)?.text, coreWord(word));
    }
  });

  // The core puts the order's notes on each paper before the cart is emptied
  // (madar-core, every_paper_of_a_round_carries_the_orders_notes).
  test("a round's papers are asked for once it is fired, not before", () async {
    final bridge = _Fake();
    final c = _container(bridge);
    final cart = c.read(cartProvider('t1').notifier);
    await cart.load();

    final firing = cart.fireOrAddRound();
    await Future<void>.delayed(Duration.zero);
    expect(bridge.papersAskedAfter, isEmpty);
    bridge.fireGate.complete(
      const TicketFiredView(
        ticketId: 'tk-1',
        queuedOffline: false,
        refused: false,
      ),
    );
    await firing;
    await Future<void>.delayed(Duration.zero);

    expect(bridge.papersAskedAfter, [1]);
  });

  test('an edit the core refuses keeps the original line', () async {
    final bridge = _Fake()..refuseReplace = true;
    final c = _container(bridge);
    final cart = c.read(cartProvider(null).notifier);
    await cart.load();

    final ok = await cart.addConfigured(
      itemId: 'latte',
      addons: const [],
      optionalIds: const [],
      qty: 2,
      replaceLineKey: _latte.key,
    );

    expect(ok, isFalse);
    expect(bridge.removes, 0, reason: 'nothing is removed before the add');
    expect(c.read(cartProvider(null)).lines, [_latte]);

    // And the sheet stays open: its commit answers false and unlatches.
    final args = ItemSheetArgs(item: _item, addons: const [], editLine: _latte);
    final sheet = c.read(itemConfigProvider(args).notifier);
    expect(await sheet.commit(notes: null), isFalse);
    expect(c.read(itemConfigProvider(args)).committing, isFalse);
  });

  group('the customer on the order', () {
    Future<(_Fake, ProviderContainer, CartNotifier)> open(
      List<CartLineView> lines,
    ) async {
      final bridge = _Fake()
        ..lines = lines
        ..meta = const CartMeta(
          name: 'Mona',
          customerId: 'c-mona',
          customerName: 'Mona',
        );
      final c = _container(bridge);
      final cart = c.read(cartProvider(null).notifier);
      await cart.load();
      return (bridge, c, cart);
    }

    test('stays through a change to a cart that is still empty', () async {
      final (bridge, _, cart) = await open([]);
      await cart.setDineIn(dineIn: true);
      expect(bridge.meta.customerId, 'c-mona');
      expect(bridge.meta.name, 'Mona');
    });

    test('goes with the last line, and comes back with its Undo', () async {
      final (bridge, c, cart) = await open([_latte]);
      await cart.swipeRemove(_latte);
      expect(bridge.meta.customerId, isNull);
      expect(bridge.meta.name, isEmpty);

      c.read(appToastProvider.notifier).runAction();
      await pumpEventQueue();
      expect(bridge.lines, [_latte]);
      expect(bridge.meta.customerId, 'c-mona');
      expect(bridge.meta.name, 'Mona');
    });

    test('never comes back over whoever was picked since', () async {
      final (bridge, c, cart) = await open([_latte]);
      await cart.swipeRemove(_latte);
      await cart.updateMeta((m) => cartMetaWith(m, customerId: 'c-omar'));
      c.read(appToastProvider.notifier).runAction();
      await pumpEventQueue();
      expect(bridge.lines, [_latte]);
      expect(bridge.meta.customerId, 'c-omar');
    });
  });

  group('Dine in goes with its order', () {
    Future<(_Fake, ProviderContainer, CartNotifier)> dineIn() async {
      final bridge = _Fake();
      final c = _container(bridge);
      final cart = c.read(cartProvider(null).notifier);
      await cart.load();
      await cart.setDineIn(dineIn: true);
      expect(c.read(dineInProvider(null)), isTrue);
      return (bridge, c, cart);
    }

    test('parked with it and back with it, never on the next one', () async {
      final (bridge, c, cart) = await dineIn();
      bridge.holdGate.complete(false);
      await cart.hold();
      expect(c.read(dineInProvider(null)), isFalse, reason: 'the next one');

      bridge.switchGate.complete(
        const DraftSwitchView(
          lines: [_latte],
          name: 'Omar',
          createdAt: '2026-09-13T09:00:00Z',
          tableTaken: false,
          notices: [],
        ),
      );
      await c.read(orderProvider.notifier).resumeDraft('d-1');
      expect(c.read(dineInProvider(null)), isTrue, reason: "Omar's again");
    });

    test('a cleared order takes it along', () async {
      final (_, c, cart) = await dineIn();
      await cart.clear();
      expect(c.read(dineInProvider(null)), isFalse);
    });

    test('a cart read again after a restart still says it', () async {
      final (bridge, _, _) = await dineIn();
      final again = _container(bridge);
      await again.read(cartProvider(null).notifier).load();
      expect(again.read(dineInProvider(null)), isTrue);
    });
  });

  // The edit page stays up beside the cart on a tablet, so the line's own + and
  // its Dine in are pressed with the page open. Its save must not undo them.
  group('an edit page open beside the cart', () {
    Future<(_Fake, ProviderContainer, ItemConfigNotifier)> open() async {
      final bridge = _Fake()..lines = [_latteAs(2)];
      final c = _container(bridge);
      await c.read(cartProvider(null).notifier).load();
      final page = itemConfigProvider(
        ItemSheetArgs(item: _item, addons: const [], editLine: _latteAs(2)),
      );
      c.listen(page, (_, _) {});
      await c.read(page.notifier).startPricing();
      return (bridge, c, c.read(page.notifier));
    }

    test('saves its own count when the cart did not change', () async {
      final (bridge, _, page) = await open();
      page.setQty(3);
      await page.commit(notes: null);
      expect(bridge.replaced, (_latte.key, 3));
    });

    test('saves the count and the way the cart gave the line since', () async {
      final (bridge, c, page) = await open();
      final cart = c.read(cartProvider(null).notifier);
      bridge.lines = [_latteAs(4)];
      await cart.load();
      bridge.lines = [_latteAs(4, way: '#in')];
      await cart.load();
      await page.commit(notes: null);
      expect(bridge.replaced, ('${_latte.key}#in', 4));
    });

    test('counts past 99, as the cart does, and never under one', () async {
      final (_, c, page) = await open();
      page.setQty(151);
      expect(c.read(itemConfigProvider(page.arg)).qty, 151);
      page.setQty(0);
      expect(c.read(itemConfigProvider(page.arg)).qty, 1);
    });

    test('follows the line into its twin, and never to another line', () {
      final both = [_latteAs(2), _latteAs(3, way: '#in')];
      expect(followCartLine(_latte.key, both, [_latteAs(5, way: '#in')]), (
        key: '${_latte.key}#in',
        qty: 5,
      ));
      // Taken off: its twin did not change, so the save is still refused.
      expect(followCartLine(_latte.key, both, [_latteAs(3, way: '#in')]), (
        key: _latte.key,
        qty: null,
      ));
    });
  });

  test('options that cannot be read are not "no options"', () async {
    final bridge = _Fake();
    final c = _container(bridge);
    final order = c.read(orderProvider.notifier);
    expect(await order.tryLoadItemModifierGroups('latte'), isNull);
    expect(c.read(appToastProvider), isNotNull, reason: 'the teller is told');
  });
}
