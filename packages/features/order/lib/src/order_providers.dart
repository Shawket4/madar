import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart';
import 'package:feature_order/src/table_stay.dart';
import 'package:feature_order/src/widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show NotifierProviderFamily;
import 'package:rust_bridge/rust_bridge.dart';

part 'cart_provider.dart';

/// Sentinel for [OrderState.copyWith]'s nullable fields, so an explicit
/// `null` can be distinguished from "leave unchanged".
const Object _unset = Object();

const CartTotals _emptyTotals = CartTotals(
  itemCount: 0,
  subtotalMinor: 0,
  discountMinor: 0,
  taxMinor: 0,
  serviceChargeMinor: 0,
  totalMinor: 0,
);

/// What a waiter does with a round not sent yet when another bill is about
/// to take the counter's cart.
enum RoundInHand { send, keep, discard }

/// A table left needing a bus by a checkout, waiting on the teller's answer.
///
/// The pair is carried (not just the id) so the prompt can name the table even
/// after the floor mirror reloads without it — the question is about a table
/// the teller was JUST standing at, and "clear table 12?" is answerable where
/// "clear this table?" is not.
@immutable
class PendingTableClear {
  const PendingTableClear(this.tableId, this.label);

  final String tableId;
  final String? label;

  @override
  bool operator ==(Object other) =>
      other is PendingTableClear &&
      other.tableId == tableId &&
      other.label == label;

  @override
  int get hashCode => Object.hash(tableId, label);
}

/// Immutable snapshot of the natives' AppModel slice the order surface
/// consumes: catalog, cart (+ start timestamp), drafts, open tickets,
/// connectivity chrome and till stats. All business logic stays in the core;
/// [OrderNotifier] only sequences bridge calls.
///
/// No message is kept here. This state used to carry a `toast` and an
/// `error` slot, and when the legacy order screen went (944b5fd5) so did the
/// only widgets that drew them: every order, cart, floor and bill message —
/// "Being edited on another till", "This bill was closed on another till", a
/// refused round — was set and shown to nobody. Messages go straight to the
/// app's one toast ([OrderNotifier.showToast] → `appToastProvider`).
@immutable
class OrderState {
  const OrderState({
    required this.isWaiter,
    required this.currency,
    this.categories = const [],
    this.combinedCategories = const [],
    this.categoryRow = const [],
    this.menuItems = const [],
    this.isLoadingCatalog = true,
    this.isSyncingData = false,
    this.menuError,
    this.drafts = const [],
    this.openTickets = const [],
    this.arrivals = const [],
    this.floorLayout,
    this.transferQueue = const [],
    this.pendingTableClear,
    this.isBusy = false,
    this.tillSalesMinor = 0,
    this.tillOrderCount = 0,
    this.displayName = '',
    this.requireTableForOrders = false,
    this.pendingCovers = const {},
  });

  // ── session ──────────────────────────────────────────────────────────────
  /// Waiter devices fire tickets instead of tendering (the natives'
  /// isWaiterDevice — a session-role check, re-derived on [OrderNotifier.init]).
  final bool isWaiter;
  final String currency;

  // Which till is open, and whether one is, is NOT kept here: it is the
  // shell's (`shellProvider.till`), the one owner every screen reads. This
  // state used to hold a copy loaded once per person — while the device was
  // still locked — and the cart went on saying "No till is open" after the
  // teller opened one (owner report 2026-09-25).

  /// The signed-in person, as the server names them. The waiter's Bills tab
  /// groups MINE by `TicketView.waiterId` when a bill carries one, else by this
  /// name's key (`isMyBill`).
  final String displayName;

  /// The shop puts every sale on a table (the org/branch rule, merged). Sell
  /// then rings rounds only: the server refuses a table-less till sale and the
  /// bar says so before the items are rung up rather than after.
  final bool requireTableForOrders;

  /// Covers chosen at seating, per table, until the first round fires.
  ///
  /// `seatTable` takes no party size and nothing on the wire stores one before
  /// a ticket exists, so the number a person picked on the free-table sheet is
  /// kept HERE — device-local, honest about its reach — and handed to
  /// `fireTicket(guestCount)` with the first round, which is where the server
  /// records it. A table cleared or unseated drops its entry.
  final Map<String, int> pendingCovers;

  // ── catalog ──────────────────────────────────────────────────────────────
  final List<CategoryView> categories;

  /// The combined categories this till shows (a selling shortcut: one entry
  /// that opens the items of several categories), as the core laid them out.
  /// Empty when the shop has none, or the server predates them.
  final List<CombinedCategoryView> combinedCategories;

  /// The category row in the core's order: the combined categories first,
  /// then every real category that is on.
  final List<CategoryRowEntryView> categoryRow;
  final List<MenuItemView> menuItems;
  final bool isLoadingCatalog;
  final bool isSyncingData;

  /// Why the menu could not be fetched, until the next try or until it is here.
  final UiText? menuError;

  // ── drafts + waiter tickets ──────────────────────────────────────────────
  final List<DraftView> drafts;
  final List<TicketView> openTickets;

  /// Today's active bookings (the arrivals list), from the offline cache.
  final List<BookingView> arrivals;

  // ── floor (offline mirror) ───────────────────────────────────────────────
  /// The branch layout + occupancy. EMPTY sections+tables = the branch has
  /// no floor configured → every table affordance stays hidden (the gate).
  final FloorLayoutView? floorLayout;
  final List<TransferQueueView> transferQueue;

  /// A table whose party just CHECKED OUT and that is now waiting to be
  /// cleared. Set the moment the sale lands; the surface that sees it asks the
  /// teller once ("clear it now?") and then drops it. Declining is not a
  /// failure — the table simply stays `dirty` on the canvas with a one-tap
  /// clear, so bussing is never silently assumed to have happened.
  final PendingTableClear? pendingTableClear;

  /// The feature gate: true only when a layout exists for this branch.
  bool get hasFloor =>
      floorLayout != null &&
      (floorLayout!.sections.isNotEmpty || floorLayout!.tables.isNotEmpty);

  // ── chrome ───────────────────────────────────────────────────────────────
  final bool isBusy;

  // ── till stats (top-bar pill) ───────────────────────────────────────────
  /// Live till totals — "EGP X · N orders", voided excluded, summed in the
  /// core (the natives' loadHistory → core.tillStats).
  final int tillSalesMinor;
  final int tillOrderCount;

  // ── derived lookups ──────────────────────────────────────────────────────
  String categoryName(String? id) =>
      categories.where((c) => c.id == id).firstOrNull?.name ?? '';

  /// The combined category with this id, when [id] names one the till shows.
  CombinedCategoryView? combinedById(String? id) =>
      combinedCategories.where((c) => c.id == id).firstOrNull;

  MenuItemView? menuItemById(String itemId) =>
      menuItems.where((i) => i.id == itemId).firstOrNull;

  OrderState copyWith({
    bool? isWaiter,
    String? currency,
    List<CategoryView>? categories,
    List<CombinedCategoryView>? combinedCategories,
    List<CategoryRowEntryView>? categoryRow,
    List<MenuItemView>? menuItems,
    bool? isLoadingCatalog,
    bool? isSyncingData,
    Object? menuError = _unset,
    List<DraftView>? drafts,
    List<TicketView>? openTickets,
    List<BookingView>? arrivals,
    Object? floorLayout = _unset,
    List<TransferQueueView>? transferQueue,
    Object? pendingTableClear = _unset,
    bool? isBusy,
    int? tillSalesMinor,
    int? tillOrderCount,
    String? displayName,
    bool? requireTableForOrders,
    Map<String, int>? pendingCovers,
  }) => OrderState(
    isWaiter: isWaiter ?? this.isWaiter,
    currency: currency ?? this.currency,
    categories: categories ?? this.categories,
    combinedCategories: combinedCategories ?? this.combinedCategories,
    categoryRow: categoryRow ?? this.categoryRow,
    menuItems: menuItems ?? this.menuItems,
    isLoadingCatalog: isLoadingCatalog ?? this.isLoadingCatalog,
    isSyncingData: isSyncingData ?? this.isSyncingData,
    menuError: identical(menuError, _unset)
        ? this.menuError
        : menuError as UiText?,
    drafts: drafts ?? this.drafts,
    openTickets: openTickets ?? this.openTickets,
    arrivals: arrivals ?? this.arrivals,
    floorLayout: identical(floorLayout, _unset)
        ? this.floorLayout
        : floorLayout as FloorLayoutView?,
    transferQueue: transferQueue ?? this.transferQueue,
    pendingTableClear: identical(pendingTableClear, _unset)
        ? this.pendingTableClear
        : pendingTableClear as PendingTableClear?,
    isBusy: isBusy ?? this.isBusy,
    tillSalesMinor: tillSalesMinor ?? this.tillSalesMinor,
    tillOrderCount: tillOrderCount ?? this.tillOrderCount,
    displayName: displayName ?? this.displayName,
    requireTableForOrders: requireTableForOrders ?? this.requireTableForOrders,
    pendingCovers: pendingCovers ?? this.pendingCovers,
  );
}

/// One paper on its way to the kitchen: a line's `chit` or `recipe`, or the
/// whole `cart` (no line).
String kitchenPrintJob(String what, String? tableId, [String line = '']) =>
    '$what|${tableId ?? ''}|$line';

/// The papers on their way to the kitchen's printer now. A second press while
/// one prints is the same press, not a second paper.
class KitchenPrinting extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// False when that paper is already printing.
  bool start(String job) {
    if (state.contains(job)) return false;
    state = {...state, job};
    return true;
  }

  void end(String job) {
    if (ref.mounted) state = {...state}..remove(job);
  }
}

final kitchenPrintingProvider = NotifierProvider<KitchenPrinting, Set<String>>(
  KitchenPrinting.new,
);

/// The order surface's notifier — the old OrderController re-homed on the
/// provider spine. Screens call methods via
/// `ref.read(orderProvider.notifier)`; rendered state flows from
/// [orderProvider] (narrow `select`s on hot paths).
/// How seating a booked party went.
enum SeatOutcome { seated, busy, failed }

class OrderNotifier extends Notifier<OrderState> {
  MadarBridge get _bridge => ref.read(bridgeProvider);

  String _tr(String key) => _bridge.tr(key: key);

  /// Route/session may have moved in the core — the old `onStateChanged`.
  void _refreshShell() => ref.read(shellProvider.notifier).refresh();

  @override
  OrderState build() {
    // Back online: a force-close the dashboard made while this till was
    // offline is found now (a teller only; a waiter holds no till).
    ref.listen(tillConnectionProvider.select((c) => c.reconnects), (_, _) {
      if (!state.isWaiter) {
        unawaited(ref.read(shellProvider.notifier).reconcileTill());
      }
    });
    // Signed out: the core put every cart away, so the next [ensureInit]
    // reads everything again, for the same person too.
    ref.listen(shellProvider.select((s) => s.session == null), (_, out) {
      if (!out) return;
      _initedFor = null;
      ref.invalidate(cartProvider);
    });
    final session = _bridge.currentSession();
    return OrderState(
      isWaiter: !takesMoney((c) => _bridge.can(cap: c)),
      currency: session?.currencyCode ?? '',
      displayName: session?.displayName ?? '',
      requireTableForOrders: session?.requireTableForOrders ?? false,
    );
  }

  /// The user id [init] last ran for; null until it has run once.
  String? _initedFor;

  /// Run [init] once per signed-in person.
  ///
  /// The shells mount Sell, Floor and Bills as TABS, so any of them can be the
  /// first thing on screen and none of them may assume another already loaded
  /// the catalog and the cart. Each calls this on appear; only the first one
  /// pays for it, and a new sign-in pays again.
  Future<void> ensureInit() async {
    final who = _bridge.currentSession()?.userId;
    if (_initedFor != null && _initedFor == who) return;
    // Somebody else's carts are not this person's: every context's view is
    // re-read from the core (which emptied them all on sign-out).
    if (_initedFor != null) ref.invalidate(cartProvider);
    _initedFor = who;
    await init();
  }

  // ── messages ───────────────────────────────────────────────────────────────

  /// Tell the teller something — through the app's ONE toast, drawn above
  /// every tab, page and sheet, so whichever order, floor or bill screen is
  /// in front (or none of them) the words are seen.
  void showToast(
    String text, {
    ChipTone tone = ChipTone.neutral,
    String? actionLabel,
    VoidCallback? action,
    double seconds = 2.6,
    String? icon,
  }) => ref
      .read(appToastProvider.notifier)
      .show(
        text,
        tone: tone,
        actionLabel: actionLabel,
        action: action,
        seconds: seconds,
        icon: icon,
      );

  /// A bridge call failed: say why, in the core's words. (It used to be kept
  /// in `OrderState.error`, which nothing has drawn since 944b5fd5 — a failed
  /// round, cart change or bill customer was silent.)
  void _fail(MadarError e) => showToast(
    UiText.error(e).of(_bridge),
    tone: ChipTone.danger,
    icon: 'xmark.circle',
  );

  // ── lifecycle ──────────────────────────────────────────────────────────────
  /// Mirror of the natives' on-appear LaunchedEffect: re-derive the session
  /// slice (a new teller may have signed in since the last mount), reconcile
  /// the till (catches a dashboard force-close — teller only; a waiter
  /// holds no till), load the catalog + cart + drafts/tickets, and ping
  /// connectivity.
  Future<void> init() async {
    final session = _bridge.currentSession();
    state = state.copyWith(
      isWaiter: !takesMoney((c) => _bridge.can(cap: c)),
      currency: session?.currencyCode ?? '',
      displayName: session?.displayName ?? '',
      requireTableForOrders: session?.requireTableForOrders ?? false,
      isLoadingCatalog: true,
    );
    // Independent bridge reads run CONCURRENTLY (FRB executes them on the
    // Rust pool) — cold-open latency is the slowest call, not the sum. If
    // reconcile discovers a force-closed till the route moves anyway, and
    // stats re-refresh after every tender, so the overlap is benign.
    // BOTH ROLES load the open tickets.
    //
    // This was waiter-only, from when the floor was a waiter's screen. It is
    // the teller's home screen now whenever the shop puts every sale on a
    // table — and with an empty ticket list the floor could not tell a party
    // who had ordered from one who had not. Every seated table read as "nobody
    // has ordered yet", every tap opened a SECOND tab on it, and the bill sheet
    // and Settle were unreachable from the room.
    //
    // The roles differ in what they may DO with a bill, not in whether they can
    // see one.
    if (state.isWaiter) {
      await Future.wait([loadCatalog(), loadOpenTickets()]);
    } else {
      await Future.wait([
        ref.read(shellProvider.notifier).reconcileTill(),
        loadCatalog(),
        loadTillStats(),
        loadOpenTickets(),
      ]);
    }
    await _fetchCatalogIfEmpty();
    await Future.wait([loadDrafts(), loadFloor()]);
    await ref.read(tillConnectionProvider.notifier).checkNow();
    // Pull the floor after connectivity is known: a layout the dashboard
    // changed while this till was closed lands without a manual data sync.
    unawaited(syncFloor());
  }

  /// Fresh device: the local mirror is EMPTY until the first server pull —
  /// don't sit on a blank menu waiting for the manual "sync data" button.
  /// Keeps the skeleton up while the pull runs; best-effort, so an OFFLINE
  /// first boot just lands on the empty state (which offers a sync action).
  Future<void> _fetchCatalogIfEmpty() async {
    if (state.menuItems.isNotEmpty || state.categories.isNotEmpty) return;
    if (_bridge.currentSession() == null) return;
    state = state.copyWith(isLoadingCatalog: true);
    UiText? failed;
    try {
      await _bridge.refreshCatalog();
    } on MadarError catch (e) {
      failed = UiText.error(e);
    } on Object {
      // Best-effort; the empty state offers another try.
    }
    if (failed != null) state = state.copyWith(menuError: failed);
    await loadCatalog();
  }

  // ── till ──────────────────────────────────────────────────────────────────
  /// Live till totals — refreshed on init and after the tender drawer
  /// closes (a placed order moves them).
  Future<void> loadTillStats() async {
    if (state.isWaiter) return;
    // `till.cash_spot_check` is "may see this till's money figures": without
    // it the core refuses the shift totals, and the sell screen keeps the
    // zeros it starts with.
    if (!_bridge.tillFiguresVisible()) return;
    final orders = await _quiet(_bridge.listTillOrders);
    if (orders == null) return;
    final stats = await _quiet(() => _bridge.tillStatsChecked(orders: orders));
    if (stats == null) return;
    state = state.copyWith(
      tillSalesMinor: stats.salesMinor,
      tillOrderCount: stats.orderCount,
    );
  }

  // ── catalog ────────────────────────────────────────────────────────────────

  /// Profiling-only synthetic catalog multiplier
  /// (`--dart-define=MADAR_SYNTH_CATALOG=N`): each real item is cloned N−1
  /// times with unique ids/names, simulating a production-size menu.
  /// Defaults to 1 (off) — the expansion branch is tree-shaken out of every
  /// build that doesn't pass the define.
  static const int _synthCatalog = int.fromEnvironment(
    'MADAR_SYNTH_CATALOG',
    defaultValue: 1,
  );

  static List<MenuItemView> _synthesize(List<MenuItemView> items) => [
    for (var i = 0; i < _synthCatalog; i++)
      for (final m in items)
        if (i == 0)
          m
        else
          MenuItemView(
            kind: m.kind,
            id: '${m.id}-synth$i',
            name: '${m.name} $i',
            description: m.description,
            categoryId: m.categoryId,
            basePriceMinor: m.basePriceMinor,
            imageUrl: m.imageUrl,
            localImagePath: m.localImagePath,
            isActive: m.isActive,
            defaultMilkAddonId: m.defaultMilkAddonId,
            allowedAddonIds: m.allowedAddonIds,
            sizes: m.sizes,
            addonSlots: m.addonSlots,
            optionalFields: m.optionalFields,
            recipes: m.recipes,
            recipeSteps: m.recipeSteps,
          ),
  ];

  Future<void> loadCatalog() async {
    try {
      final categories = await _bridge.listCategories();
      final menuItems = await _bridge.listMenuItems();
      // The row and what a combined category opens are the core's answers
      // (madar-shared's rule over the local rows); the screen draws them.
      final combined = await _bridge.listCombinedCategories();
      final row = await _bridge.categoryRow();
      state = state.copyWith(
        categories: categories,
        combinedCategories: combined,
        categoryRow: row,
        menuItems: _synthCatalog > 1 ? _synthesize(menuItems) : menuItems,
        menuError: menuItems.isEmpty ? state.menuError : null,
        isLoadingCatalog: false,
      );
    } on MadarError catch (e) {
      state = state.copyWith(isLoadingCatalog: false);
      _fail(e);
    }
  }

  /// Manual "sync server data" — re-pulls the catalog (menu, add-ons,
  /// payment methods, discounts), then re-projects.
  Future<void> refreshServerData() async {
    if (state.isSyncingData) return;
    state = state.copyWith(isSyncingData: true, menuError: null);
    try {
      await _bridge.refreshCatalog();
      await loadCatalog();
      // The catalog pull also refreshed the floor/held mirrors — re-project.
      // (refreshCatalog pulls the floor itself, so no second fetch here.)
      await Future.wait([loadDrafts(), loadFloor()]);
      showToast(
        _tr('chrome.sync_done'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    } on MadarError catch (e) {
      // An expired / missing bearer must open the re-auth flow, not
      // dead-end in a toast — the teller can fix it right there.
      if (e is MadarError_Unauthenticated) {
        ref.read(reauthRequestProvider.notifier).request();
      } else {
        // Said where the button is, and it stays: a toast is gone in 2.6 s.
        state = state.copyWith(menuError: UiText.error(e));
      }
    } finally {
      state = state.copyWith(isSyncingData: false);
    }
  }

  /// Deterministic in the core (pure function of name + dark), but reached
  /// over FFI — memoized here so grid/tab builds don't cross the bridge on
  /// every frame.
  final _styleCache = <(String, bool), CatStyleView>{};

  CatStyleView categoryStyle(String name, {required bool dark}) =>
      _styleCache[(name, dark)] ??= _bridge.categoryStyle(
        name: name,
        dark: dark,
      );

  /// The built-in catalogue's art for a category kind, as SVG text, or null
  /// for a kind this build does not hold. Compiled into the core (so it is
  /// there offline) and constant for the build: memoized, so a grid build
  /// does not cross the bridge once per box.
  final _artCache = <String, String?>{};

  String? categoryArt(String key) =>
      _artCache.putIfAbsent(key, () => _bridge.categoryArt(key: key));

  // ── item customization ─────────────────────────────────────────────────────
  /// The item's addons with charged prices resolved by the core.
  Future<List<ItemAddonView>> loadItemAddons(String itemId) async =>
      await _quiet(() => _bridge.listItemAddons(itemId: itemId)) ?? const [];

  /// The item's MODIFIER GROUPS (unified-model projection) — display-ready
  /// groups with constraints + charged prices resolved by the core.
  Future<List<ModifierGroupView>> loadItemModifierGroups(String itemId) async =>
      await tryLoadItemModifierGroups(itemId) ?? const [];

  /// The same, but null when the read FAILED — so a caller deciding whether
  /// an item needs its sheet can tell "no options" from "could not ask". A
  /// failure used to read as "no options", and an item with a required size
  /// or milk went into the cart without its sheet. The failure is said.
  Future<List<ModifierGroupView>?> tryLoadItemModifierGroups(
    String itemId,
  ) async {
    try {
      return await _bridge.listItemModifierGroups(itemId: itemId);
    } on MadarError catch (e) {
      ref.read(tillConnectionProvider.notifier).reportError(e);
      showToast(
        _tr('order.options_unavailable'),
        tone: ChipTone.warning,
        icon: 'exclamationmark.triangle',
      );
      return null;
    }
  }

  /// The item's DOSES for a line of [sizeLabel] (a coffee dose in grams): what
  /// the sheet's wheels show under the sizes. The core answers every stop a
  /// wheel can rest on and where it starts for that size; an item with no
  /// dose answers none. A core that cannot answer has no wheel: the line is
  /// then made at the size's own amount, as the core makes any line that
  /// says nothing about its dose.
  Future<List<ItemDoseView>> loadItemDoses(
    String itemId, {
    String? sizeLabel,
  }) async {
    try {
      return await _bridge.listItemDoses(itemId: itemId, sizeLabel: sizeLabel);
    } on MadarError catch (e) {
      ref.read(tillConnectionProvider.notifier).reportError(e);
      return const [];
    } on Object {
      return const [];
    }
  }

  /// What the configured line would cost — the item sheet's figures, priced
  /// by the core's own resolver so the sheet and the cart always agree. Null
  /// when the core could not price it (the sheet then shows no figure rather
  /// than a guessed one).
  Future<LinePreviewView?> previewConfiguredLine({
    required String itemId,
    required List<AddonSelection> addons,
    required List<String> optionalIds,
    required int qty,
    List<DoseSelection> doses = const [],
    String? sizeLabel,
  }) => _quiet(
    () => _bridge.previewConfiguredLine(
      itemId: itemId,
      sizeLabel: sizeLabel,
      addons: addons,
      doses: doses,
      optionalFieldIds: optionalIds,
      qty: qty,
    ),
  );

  /// Check a selection against the item's group constraints (min/max/required).
  /// Empty = valid. Errors degrade to "valid" (`_quiet`) — enforcement is a UX
  /// nicety; the core's resolver stays defensive either way.
  Future<List<GroupViolationView>> validateItemSelections({
    required String itemId,
    required List<AddonSelection> addons,
    required List<String> optionalIds,
  }) async =>
      await _quiet(
        () => _bridge.validateItemSelections(
          itemId: itemId,
          addons: addons,
          optionalFieldIds: optionalIds,
        ),
      ) ??
      const [];

  /// Live recipe preview for the current selection — pure + cheap, so the
  /// sheet recomputes per toggle (online or offline).
  Future<List<ComputedRecipeLineView>> recipePreview({
    required String itemId,
    required List<AddonSelection> addons,
    required List<String> optionalIds,
    List<DoseSelection> doses = const [],
    String? sizeLabel,
  }) async => kEdition
      ? const []
      : await _quiet(
              () => _bridge.computeRecipe(
                itemId: itemId,
                sizeLabel: sizeLabel,
                addons: addons,
                doses: doses,
                optionalFieldIds: optionalIds,
              ),
            ) ??
            const [];

  // ── drafts / held orders ───────────────────────────────────────────────────
  Future<void> loadDrafts() async {
    final drafts = await _quiet(_bridge.listDrafts);
    state = state.copyWith(drafts: drafts ?? state.drafts);
  }

  /// The park / resume in flight, if any. A second tap while one is running
  /// joins it instead of starting another — two parks of one cart were two
  /// drafts of one order.
  Future<void>? _heldOp;

  Future<void> _heldOnce(Future<void> Function() op) {
    final running = _heldOp;
    if (running != null) return running;
    final job = op();
    _heldOp = job;
    return job.whenComplete(() {
      if (identical(_heldOp, job)) _heldOp = null;
    });
  }

  /// The cart of one context (null = takeaway).
  CartNotifier cartOf(String? tableId) =>
      ref.read(cartProvider(tableId).notifier);

  /// Resume a held order into ITS OWN context's cart — the counter's for a
  /// table-less draft, that table's for one parked on a table. Nothing is
  /// switched: [fromTableId] is only the cart the request came from, parked
  /// first when [parkInHand] (the strip's tab-style switch).
  ///
  /// Returns where the draft landed (`tableId` null = takeaway), or null
  /// when nothing moved (refused, locked, or another park/resume running).
  ///
  /// An order someone else started may need a manager: the core decides, and
  /// [askManager] (the approval sheet) is shown only when it says so.
  Future<({String? tableId})?> resumeDraft(
    String id, {
    String? fromTableId,
    bool parkInHand = false,
    Future<ApprovalView?> Function(String reason)? askManager,
  }) async {
    if (_heldOp != null) {
      await _heldOp;
      return null;
    }
    // Decided synchronously: an allowed resume claims the held op in this
    // same turn, so a double tap still resumes once.
    final pending = _clearDraftAct('resume', id, askManager);
    final cleared = pending is Future ? await pending : pending;
    if (!cleared.ok || (pending is Future && _heldOp != null)) return null;
    ({String? tableId})? landed;
    await _heldOnce(() async {
      landed = await _resume(
        id,
        fromTableId,
        parkInHand: parkInHand,
        approval: cleared.approval,
      );
    });
    return landed;
  }

  /// The core's answer for a queue act on a held order, and the manager's
  /// approval when it asks for one. `ok` false when refused or dismissed.
  FutureOr<({bool ok, ApprovalView? approval})> _clearDraftAct(
    String act,
    String id,
    Future<ApprovalView?> Function(String reason)? askManager,
  ) {
    final decision = _bridge.decideDraftAct(act: act, id: id);
    switch (decision.outcome) {
      case 'allow':
        return (ok: true, approval: null);
      case 'needs_approval' when askManager != null:
        return askManager(
          decision.reason,
        ).then((approval) => (ok: approval != null, approval: approval));
      default:
        showToast(decision.reason, tone: ChipTone.warning, icon: 'lock');
        return (ok: false, approval: null);
    }
  }

  Future<({String? tableId})?> _resume(
    String id,
    String? fromTableId, {
    required bool parkInHand,
    ApprovalView? approval,
  }) async {
    var draft = state.drafts.where((d) => d.id == id).firstOrNull;
    if (draft == null) {
      await loadDrafts();
      draft = state.drafts.where((d) => d.id == id).firstOrNull;
    }
    if (draft?.lockedByOther ?? false) {
      showToast(_tr('tables.locked'), tone: ChipTone.warning, icon: 'lock');
      return null;
    }
    HeldParkInput park(CartState c) => HeldParkInput(
      name: c.meta.name,
      draftId: c.meta.draftId,
      startedAt: c.meta.startedAt,
    );
    final from = ref.read(cartProvider(fromTableId));
    final target = ref.read(cartProvider(draft?.tableId));
    final DraftSwitchView view;
    try {
      view = await _bridge.switchToDraft(
        fromTableId: fromTableId,
        id: id,
        parkInHand: parkInHand ? park(from) : null,
        parkAtTarget: park(target),
        approval: approval,
      );
    } on MadarError catch (e) {
      // Refused before anything moved: every cart is exactly as it was.
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      await loadDrafts();
      return null;
    }
    await Future.wait([
      cartOf(fromTableId).load(),
      if (view.tableId != fromTableId) cartOf(view.tableId).load(),
      loadDrafts(),
      loadFloor(),
    ]);
    // Said after the carts reloaded (a reload toasts its own news, and the
    // app shows one toast: this one must be the one left standing). The
    // core's words: what moved on the menu since the order was parked — it
    // now rings at today's prices — and a table taken on the way.
    final said = [...view.notices, if (view.tableTaken) _tr('tables.taken')];
    if (said.isNotEmpty) {
      showToast(
        said.join(' · '),
        tone: ChipTone.warning,
        icon: view.notices.isEmpty ? 'table' : 'exclamationmark.circle',
        seconds: view.notices.isEmpty ? 4 : 10,
      );
    }
    _refreshShell();
    return (tableId: view.tableId);
  }

  /// Legacy auto-labels ("14:05") from before free-text names — not names.
  /// The one copy: the strip used to keep its own, with an escaped `$` that
  /// never matched anything.
  static bool looksLikeTimeLabel(String s) =>
      RegExp(r'^\d{1,2}:\d{2}$').hasMatch(s.trim());

  /// Rename a PARKED order in place — no restore, no re-park, nothing
  /// displaced. The only route before this was through the live cart, which
  /// meant throwing away whatever the till was in the middle of just to fix
  /// a label, so in practice nobody ever did.
  Future<void> renameDraft(String id, String name) async {
    try {
      await _bridge.renameDraft(id: id, name: name);
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return;
    }
    await loadDrafts();
  }

  /// Discard a parked order. One someone else started follows the void
  /// rules; [askManager] is shown when the core asks for a manager.
  Future<void> discardDraft(
    String id, {
    Future<ApprovalView?> Function(String reason)? askManager,
  }) async {
    final cleared = await _clearDraftAct('discard', id, askManager);
    if (!cleared.ok) return;
    try {
      await _bridge.discardDraft(id: id, approval: cleared.approval);
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
    await Future.wait([loadDrafts(), loadFloor()]);
  }

  /// A bill was charged through the shared Charge drawer, which took the
  /// money, printed the receipt and asks about the table itself. What is
  /// left is the board: bus the table in the local mirror so the room is
  /// right before the next pull, reload the bills and the floor, and let the
  /// shell know a sale landed on the till. [table] is the charged bill's own:
  /// the bill itself has left the open ones by now.
  Future<void> afterBillCharged(String? table) async {
    if (table != null) await _busTableLocally(table);
    await Future.wait([loadOpenTickets(), loadFloor(), loadTillStats()]);
    _refreshShell();
  }

  /// Mark a table as needing a bus after its party checked out. The server
  /// does the same walk on settle/complete; this keeps the LOCAL mirror in
  /// step so the canvas is right the instant the sale lands (and offline).
  Future<void> _busTableLocally(String tableId) async {
    await _quiet(() async {
      await _bridge.mirrorTableStatus(tableId: tableId, status: 'dirty');
      return true;
    });
  }

  /// Hand a table straight back to the room — no bussing step. Used when no
  /// party vacated it (a void, a move, an unassign).
  Future<void> _freeTableLocally(String tableId) async {
    await _quiet(() async {
      await _bridge.mirrorTableStatus(tableId: tableId, status: 'free');
      return true;
    });
  }

  /// Queue the "clear it now?" question for the surface that can ask it.
  /// Never asks about a table that is not on this branch's floor (a cart can
  /// carry a stale table id), so the teller is never prompted about a table
  /// they cannot see.
  void _askToClear(String tableId, String? label) {
    final known = state.floorLayout?.tables
        .where((t) => t.id == tableId)
        .firstOrNull;
    if (state.floorLayout != null && known == null) return;
    state = state.copyWith(
      pendingTableClear: PendingTableClear(tableId, label ?? known?.label),
    );
  }

  /// The teller answered "clear it" — the table goes back to the room.
  Future<void> clearPendingTable() async {
    final pending = state.pendingTableClear;
    state = state.copyWith(pendingTableClear: null);
    if (pending == null) return;
    await clearTable(pending.tableId);
  }

  /// Bus a table clean: it has been cleared for real, so it goes back to the
  /// room. The teller's one-tap answer on the tables screen, and the same walk
  /// the post-checkout prompt takes when they say "clear it now".
  Future<void> clearTable(String tableId) async {
    // The failure toast is the error's own; saying "cleared" on top of it would
    // contradict the message directly above.
    if (!await _clearTableOnServer(tableId)) return;
    _dropPendingCovers(tableId);
    showToast(
      _tr('tables.cleared'),
      tone: ChipTone.success,
      icon: 'checkmark.circle',
    );
  }

  /// The teller answered "not yet" — the table STAYS `dirty`, visible on the
  /// canvas with a one-tap clear. Dismissing the question is a decision, not
  /// a no-op, so nothing about the table changes here.
  void dismissPendingTableClear() =>
      state = state.copyWith(pendingTableClear: null);

  // ── floor canvas + transfer waitlist ───────────────────────────────────────
  /// Re-project the floor from the local mirrors (instant, offline-safe).
  Future<void> loadFloor() async {
    // Free has no floor, tables or bookings: nothing is projected, and every
    // table affordance (`hasFloor`) stays hidden. A downgraded shop keeps its
    // layout in the mirror, untouched, for the day it upgrades.
    if (!ref.read(entitlementsProvider).has(PlanFeature.floor)) {
      state = state.copyWith(
        floorLayout: null,
        transferQueue: const [],
        arrivals: const [],
      );
      return;
    }
    final layout = await _quiet(_bridge.floorLayout);
    final queue = await _quiet(_bridge.listTransferQueue);
    final arrivals = await _quiet(_bridge.listArrivals);
    state = state.copyWith(
      floorLayout: layout ?? state.floorLayout,
      transferQueue: queue ?? state.transferQueue,
      arrivals: arrivals ?? state.arrivals,
    );
  }

  /// A booked party arrived at their table: mark the booking seated
  /// (optimistic + queued) and point the LIVE order at that table under the
  /// guest's name, so the fire that follows links back to the booking.
  /// Seat a party on a free table: open a tab, take the table, order nothing.
  ///
  /// The floor's primary gesture. This used to be `setCartTable`, which wrote
  /// nothing but local UI state — so the table stayed free on the canvas and on
  /// every other device until somebody fired a round, and two tellers could
  /// seat the same table without either seeing the other.
  ///
  /// The cart is bound too, so the very next thing a teller does — adding items
  /// — lands on this ticket rather than nowhere.
  /// Seat a party: take the table, and point the cart at it.
  ///
  /// No ticket is opened. Sitting down is not a bill — the tab starts with the
  /// party's first round, which claims the table they are already sitting at.
  /// So the only state that changes here is the room's — no cart moves.
  ///
  /// [covers] is what the person picked on the free-table sheet; it is kept
  /// device-locally (see [OrderState.pendingCovers]) until the first round
  /// carries it to the server. Taking the order is a separate step: the
  /// table's own order screen, over the table's own cart.
  Future<void> seatTable(FloorTableStateView t, {int? covers}) async {
    try {
      // The covers ride the hold: every device and the bill's first round
      // read them from the core, not from this till's memory.
      await _bridge.seatTable(tableId: t.id, covers: covers);
    } on MadarError catch (e) {
      // A taken table comes back as a conflict, and the message names it. The
      // canvas is reloaded so the teller sees who has it rather than being told
      // "no" about a table that still looks free.
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      await loadFloor();
      return;
    }
    if (covers != null && covers > 0) setPendingCovers(t.id, covers);
    await loadFloor();
    _refreshShell();
  }

  /// "Staying longer": what staff said about the party at [tableId]. Kept on
  /// this device at once and on every other once it drains.
  Future<void> setStay(String tableId, StayAnswer said) async {
    try {
      switch (said) {
        case StayMinutes(:final minutes):
          await _bridge.stayLonger(tableId: tableId, minutes: minutes);
        case StayUntil(:final at):
          await _bridge.stayUntil(tableId: tableId, at: at);
        case StayUsual():
          await _bridge.stayUsual(tableId: tableId);
      }
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
    await loadFloor();
  }

  /// Remember the party size picked for [tableId] until its first round fires.
  void setPendingCovers(String tableId, int covers) => state = state.copyWith(
    pendingCovers: {...state.pendingCovers, tableId: covers},
  );

  void _dropPendingCovers(String? tableId) {
    if (tableId == null || !state.pendingCovers.containsKey(tableId)) return;
    final next = Map<String, int>.of(state.pendingCovers)..remove(tableId);
    state = state.copyWith(pendingCovers: next);
  }

  /// A table-less bill for a branch with no floor: the waiter's "+ New bill",
  /// which asks only for a name. The cart is the counter's; the name rides on
  /// the first round as the ticket's customer.
  /// [customer] is a real customer picked for it; a typed name makes none.
  /// False when the counter's cart still holds someone else's order (said).
  Future<bool> startNewBill(String? guestName, {CustomerView? customer}) async {
    if (!await lendCounterCart(null)) return false;
    await cartOf(null).updateMeta(
      (m) => cartMetaWith(
        m,
        name: guestName?.trim() ?? '',
        customerId: customer?.id,
      ),
    );
    return true;
  }

  /// The bill whose unfired round a waiter left in the counter's cart.
  String? _roundFor;

  /// Lend the counter's cart to bill [ticketId] (null = a new one). An order
  /// already in it is somebody else's and is parked first; only the round a
  /// waiter began for this same bill carries on. False when it could not be
  /// parked (said).
  Future<bool> lendCounterCart(String? ticketId) async {
    final cart = cartOf(null);
    await cart.load();
    final sameRound =
        state.isWaiter && ticketId != null && _roundFor == ticketId;
    if (!sameRound && !await cart.parkForNext()) return false;
    _roundFor = ticketId;
    cart.selectTicket(ticketId);
    return true;
  }

  /// A waiter's round still in the counter's cart, not sent, when bill
  /// [ticketId] (null = a new one) is about to take the cart. The waiter is
  /// asked what becomes of it first ([settleRoundInHand]): parked unseen, it
  /// waited for a cashier to find it.
  Future<bool> roundInHand(String? ticketId) async {
    if (!state.isWaiter) return false;
    if (ticketId != null && _roundFor == ticketId) return false;
    await cartOf(null).load();
    return ref.read(cartProvider(null)).lines.isNotEmpty;
  }

  /// Do what the waiter picked for the round in hand. False when it is still
  /// in the cart: its bill is gone, or the send or the park was refused (said).
  Future<bool> settleRoundInHand(RoundInHand choice) async {
    final cart = cartOf(null);
    switch (choice) {
      case RoundInHand.send:
        final bill = _roundFor;
        // A bill closed meanwhile would take the round as a new bill.
        if (bill != null && !state.openTickets.any((t) => t.id == bill)) {
          showToast(
            _tr('bill.gone'),
            tone: ChipTone.warning,
            icon: 'xmark.circle',
          );
          return false;
        }
        cart.selectTicket(bill);
        final sent = await cart.fireOrAddRound();
        if (!sent) cart.selectTicket(null);
        return sent;
      case RoundInHand.keep:
        return await cart.parkForNext();
      case RoundInHand.discard:
        await cart.clear();
        return true;
    }
  }

  /// The bill's screen has the counter's cart no more. What was not fired is
  /// parked, or a teller's next sale would have it; a waiter has no parked
  /// strip, so theirs waits here for the same bill.
  Future<void> takeCounterCartBack() async {
    final cart = cartOf(null)..selectTicket(null);
    if (!state.isWaiter) await cart.parkForNext();
  }

  /// Give a seated table back without a sale — they left before ordering, or
  /// the wrong table was tapped. Nobody ate, so it goes straight back to the
  /// room rather than waiting to be bussed.
  Future<void> unseatTable(String tableId) async {
    try {
      await _bridge.unseatTable(tableId: tableId);
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
    // Nobody is left to eat what was being rung up for them.
    await cartOf(tableId).clear();
    _dropPendingCovers(tableId);
    await loadFloor();
    _refreshShell();
  }

  /// Seat a booked party at [tableIds] (two when they are pushed together,
  /// none for a booking without a table). The party size becomes the covers
  /// the first round will carry. [alreadyHere]: the people sitting there are
  /// this party. [theyLeft]: nobody is there any more, and an unpaid bill stays
  /// open at no table. A table somebody else has is [SeatOutcome.busy], for the
  /// caller to offer another; any other refusal is said here.
  Future<SeatOutcome> seatBookingAt(
    String bookingId, {
    required List<String> tableIds,
    required String? tableLabel,
    required String? guest,
    int? partySize,
    bool alreadyHere = false,
    bool theyLeft = false,
  }) async {
    try {
      await _bridge.seatBookingAt(
        bookingId: bookingId,
        tableIds: tableIds,
        alreadyHere: alreadyHere,
        theyLeft: theyLeft,
      );
    } on MadarError catch (e) {
      if (e is MadarError_Server && e.code == 'BOOKED_TABLE_BUSY') {
        return SeatOutcome.busy;
      }
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return SeatOutcome.failed;
    }
    if (theyLeft) {
      // The core parked what the last party had rung up; the screens' copies
      // follow.
      for (final t in tableIds) {
        await cartOf(t).load();
      }
      await loadDrafts();
    }
    final tableId = tableIds.firstOrNull;
    if (tableId != null && !alreadyHere && (partySize ?? 0) > 0) {
      setPendingCovers(tableId, partySize!);
    }
    final guestName = (guest?.trim().isNotEmpty ?? false)
        ? guest!.trim()
        : null;
    // The booking rides on the cart it seats — that table's own, or the
    // counter's when the booking names no table. Never the one on screen.
    await cartOf(tableId).updateMeta(
      (m) => cartMetaWith(
        m,
        bookingId: bookingId,
        guestName: guestName,
        name: guestName ?? m.name,
        tableLabel: (tableLabel?.isNotEmpty ?? false)
            ? tableLabel
            : m.tableLabel,
      ),
    );
    showToast(
      _tr('tables.booking_seated'),
      tone: ChipTone.success,
      icon: 'checkmark.circle',
    );
    await loadFloor();
    _refreshShell();
    return SeatOutcome.seated;
  }

  /// Whichever cart this booking was seating forgets it.
  Future<void> _forgetBooking(String bookingId) async {
    final tables = state.floorLayout?.tables ?? const <FloorTableStateView>[];
    for (final table in <String?>[
      null,
      ...tables.where((t) => t.bookingId == bookingId).map((t) => t.id),
    ]) {
      final cart = ref.read(cartProvider(table));
      if (cart.meta.bookingId == bookingId) {
        await cartOf(table).updateMeta((m) => cartMetaWith(m, bookingId: null));
      }
    }
  }

  /// "Not here yet": the party was seated by mistake, so the booking waits
  /// again (optimistic + queued). [keepTable]: others sit there, and the table
  /// and all that is on it are theirs. False when the booking came back with no
  /// table; null when it was refused, which is said here.
  Future<bool?> unseatBooking(
    String bookingId, {
    required bool keepTable,
  }) async {
    final at = [
      for (final t
          in state.floorLayout?.tables ?? const <FloorTableStateView>[])
        if (t.bookingId == bookingId) t.id,
    ];
    final bool hasTable;
    try {
      hasTable = await _bridge.unseatBooking(
        bookingId: bookingId,
        keepTable: keepTable,
      );
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return null;
    }
    await _forgetBooking(bookingId);
    if (!keepTable) {
      // The core parked what was being rung up; the screens' copies follow.
      for (final t in at) {
        await cartOf(t).load();
        _dropPendingCovers(t);
      }
      await loadDrafts();
    }
    showToast(
      _tr(hasTable ? 'tables.not_here_done' : 'tables.not_here_no_table'),
      tone: hasTable ? ChipTone.success : ChipTone.warning,
      icon: 'calendar',
    );
    await loadFloor();
    _refreshShell();
    return hasTable;
  }

  /// Give a clashing booking another table. A guest who is here sits down at it;
  /// for one still to come the server moves the booking, and says if it cannot.
  Future<void> giveBookingTable(
    ClashAlertView a,
    BookingView? b,
    String tableId,
    String? tableLabel,
  ) async {
    if (b?.arrivedAt != null) {
      final went = await seatBookingAt(
        a.bookingId,
        tableIds: [tableId],
        tableLabel: tableLabel,
        guest: a.guestName,
        partySize: a.partySize,
      );
      if (went == SeatOutcome.busy) {
        showToast(
          _tr('tables.taken_now').replaceAll('{table}', tableLabel ?? ''),
          tone: ChipTone.warning,
          icon: 'xmark.circle',
        );
        await loadFloor();
      }
      return;
    }
    try {
      await _bridge.giveBookingTable(bookingId: a.bookingId, tableId: tableId);
      showToast(
        _tr('tables.moved'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    } on MadarError catch (e) {
      _fail(e);
    }
    await loadFloor();
  }

  /// "Wait": staff know, and the guest waits for the table.
  Future<void> waitForTable(String bookingId) async {
    try {
      _bridge.clashWait(bookingId: bookingId);
    } on MadarError catch (e) {
      _fail(e);
    }
    await loadFloor();
  }

  /// "They're here": the guest is at the door, not seated yet.
  Future<void> bookingArrived(String bookingId) async {
    try {
      await _bridge.bookingArrived(bookingId: bookingId);
    } on MadarError catch (e) {
      _fail(e);
    }
    await loadFloor();
  }

  /// The party never came: release their table (optimistic + queued).
  Future<void> noShowBooking(String bookingId) async {
    try {
      await _bridge.noShowBooking(bookingId: bookingId);
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return;
    }
    await _forgetBooking(bookingId);
    showToast(
      _tr('tables.booking_no_show'),
      tone: ChipTone.warning,
      icon: 'xmark.circle',
    );
    await loadFloor();
  }

  /// PULL the floor from the server, then re-project. This is what makes a
  /// dashboard layout edit show up: the mirror only changes when something
  /// fetches. Called on opening a floor surface, on a `floor.*` realtime
  /// event, and by the safety poll while realtime is down. Best-effort —
  /// offline just re-projects what's already mirrored.
  Future<void> syncFloor() async {
    await _quiet(() async {
      await _bridge.refreshFloor();
      return true;
    });
    // The room AND its bills. Which tables have ordered is part of the floor's
    // state, not a separate concern — and where the floor is the home screen
    // there is nothing else that would have loaded them.
    await Future.wait([loadFloor(), loadOpenTickets()]);
  }

  /// Clear a bussed table: the one human act the server cannot derive. The
  /// teller's one-tap answer on the tables screen, and the same walk the
  /// post-checkout prompt takes when they say "clear it now". Offline-safe.
  /// Returns whether the table actually cleared.
  ///
  /// It used to return void after swallowing the error, so every caller
  /// announced success even when the clear had failed — the teller was told the
  /// table was free while the canvas still showed it red.
  Future<bool> _clearTableOnServer(String tableId) async {
    var ok = true;
    try {
      await _bridge.clearTable(tableId: tableId);
      // The core emptied its cart with it; the screen's copy goes too.
      await cartOf(tableId).clear();
    } on MadarError catch (e) {
      ok = false;
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
    await loadFloor();
    return ok;
  }

  /// Turn a table back over: release whatever the POS may release, then mark
  /// it available. The teller's counterpart to seating.
  ///
  /// A live WAITER TICKET is never silently orphaned — its bill still has to
  /// be settled or moved, so the action refuses and says so. A parked held
  /// order simply DETACHES (the order survives, table-less, in the strip).
  Future<bool> makeTableAvailable(
    FloorTableStateView table, {
    TicketView? ticket,
  }) async {
    if (ticket != null) {
      showToast(
        _tr('tables.settle_first'),
        tone: ChipTone.warning,
        icon: 'fork.knife',
      );
      return false;
    }
    if (table.heldOrderId != null) {
      if (table.heldLockedByOther) {
        showToast(_tr('tables.locked'), tone: ChipTone.warning, icon: 'lock');
        return false;
      }
      // Detach first: the server buses the freed table, and the status op
      // queued right behind it lands the table on `free`.
      if (!await assignDraftTable(table.heldOrderId!, null)) return false;
    }
    // TWO DIFFERENT ACTS, one button.
    //
    // A table waiting to be bussed is CLEARED: somebody ate, and a person is
    // saying the plates are gone. A table where a party is sitting with nothing
    // ordered is UNSEATED: they left before ordering, or the wrong table was
    // tapped, and there is nothing to bus because nobody ate. Sending both
    // through `clear_table` worked, but it wrote "cleared" into the ledger for a
    // table nobody had eaten at — and the ledger is the thing you read back
    // months later to find out what happened.
    final ok = table.status == 'seated'
        ? await _unseat(table.id)
        : await _clearTableOnServer(table.id);
    if (!ok) return false;
    showToast(
      _tr('tables.freed'),
      tone: ChipTone.success,
      icon: 'checkmark.circle',
    );
    return true;
  }

  Future<bool> _unseat(String tableId) async {
    try {
      await _bridge.unseatTable(tableId: tableId);
      return true;
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return false;
    }
  }

  /// Assign / move / unassign a PARKED draft's table (loud on conflicts).
  Future<bool> assignDraftTable(
    String draftId,
    String? tableId, {
    String? announceLabel,
  }) async {
    try {
      await _bridge.assignDraftTable(id: draftId, tableId: tableId);
    } on MadarError catch (e) {
      showToast(_bridge.humanMessage(e), tone: ChipTone.warning, icon: 'table');
      return false;
    }
    await Future.wait([loadDrafts(), loadFloor()]);
    if (announceLabel != null) {
      showToast(
        _tr('drafts.on_table').replaceAll('{table}', announceLabel),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    }
    return true;
  }

  /// Move the party on [tableA] to [tableB], or swap the two parties.
  ///
  /// Says "Moved" only when the core says it moved (or queued it offline);
  /// a refusal says why, and the room is re-read either way. Returns whether
  /// it moved.
  Future<bool> swapTables(String tableA, String tableB) async {
    var ok = true;
    try {
      await _bridge.swapFloorTables(tableA: tableA, tableB: tableB);
    } on MadarError catch (e) {
      ok = false;
      showToast(
        '${_tr('tables.move_failed')} · ${_bridge.humanMessage(e)}',
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
    if (ok) {
      // Device-local covers follow their party too, until the core's arrive.
      final pa = state.pendingCovers[tableA];
      final pb = state.pendingCovers[tableB];
      final next = Map<String, int>.of(state.pendingCovers)
        ..remove(tableA)
        ..remove(tableB);
      if (pa != null) next[tableB] = pa;
      if (pb != null) next[tableA] = pb;
      state = state.copyWith(pendingCovers: next);
    }
    // Both roles: see the note in `init`. A floor without its bills is a floor
    // that cannot tell you which tables have ordered. The carts too: what is
    // rung up and not sent moved with its party.
    await Future.wait([
      loadDrafts(),
      loadFloor(),
      loadOpenTickets(),
      cartOf(tableA).load(),
      cartOf(tableB).load(),
    ]);
    if (ok) {
      showToast(
        _tr('tables.moved'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    }
    return ok;
  }

  /// The covers known for [tableId]: the core's (the host's count, kept on
  /// the table and sent to the server), else this till's pending count.
  int? coversOn(String? tableId) {
    if (tableId == null) return null;
    final onTable = state.floorLayout?.tables
        .where((t) => t.id == tableId)
        .firstOrNull
        ?.covers;
    return onTable ?? state.pendingCovers[tableId];
  }

  /// Queue a party for a move (a section, or one specific table).
  Future<void> createTransfer({
    required String occupantKind,
    required String occupantId,
    String? targetSectionId,
    String? targetTableId,
    String? note,
  }) async {
    try {
      await _bridge.createTransfer(
        occupantKind: occupantKind,
        occupantId: occupantId,
        targetSectionId: targetSectionId,
        targetTableId: targetTableId,
        note: note,
      );
      showToast(_tr('tables.queued'), tone: ChipTone.success, icon: 'clock');
    } on MadarError catch (e) {
      showToast(_bridge.humanMessage(e), tone: ChipTone.warning, icon: 'clock');
    }
    await loadFloor();
  }

  Future<void> cancelTransfer(String id) async {
    await _quiet(() async {
      await _bridge.cancelTransfer(id: id);
      return true;
    });
    await loadFloor();
  }

  /// Seat a waiting party on [tableId] (must satisfy its wish).
  Future<bool> fulfillTransfer(String id, String tableId) async {
    try {
      await _bridge.fulfillTransfer(id: id, tableId: tableId);
      showToast(
        _tr('tables.moved'),
        tone: ChipTone.success,
        icon: 'checkmark.circle',
      );
    } on MadarError catch (e) {
      showToast(_bridge.humanMessage(e), tone: ChipTone.warning, icon: 'table');
      return false;
    }
    await Future.wait([loadDrafts(), loadFloor()]);
    return true;
  }

  // ── waiter (dine-in tickets) ───────────────────────────────────────────────

  /// Who an OPEN bill is for (null takes them off). The core keeps the choice,
  /// shows it at once and sends it to the other tills; the settle carries it.
  /// False when it was refused (and said).
  Future<bool> setBillCustomer(String ticketId, String? customerId) async {
    try {
      _bridge.setTicketCustomer(ticketId: ticketId, customerId: customerId);
    } on MadarError catch (e) {
      _fail(e);
      return false;
    }
    await loadOpenTickets();
    return true;
  }

  /// An Undo's way back: [to] on the bill again, only while it is open and
  /// still names [from]. Whether it was put back.
  Future<bool> replaceBillCustomer(
    String ticketId, {
    required String? from,
    required String? to,
  }) async {
    final bill = state.openTickets.where((t) => t.id == ticketId).firstOrNull;
    if (bill == null || bill.customerId != from) return false;
    return await setBillCustomer(ticketId, to);
  }

  Future<void> loadOpenTickets() async {
    final tickets = await _quiet(_bridge.listOpenTickets);
    if (tickets == null) return;
    state = state.copyWith(openTickets: tickets);
  }

  /// Send ONE cart line to the kitchen printer as a chit.
  ///
  /// A chit is a different document from a receipt, not a shorter one: the
  /// item, the count, what was changed and the table, and nothing about money.
  /// Per line on purpose — a chit follows its plate, so the grill never reads
  /// the bar's work.
  ///
  /// Deliberately NOT a fire: this prints paper and changes no state. A teller
  /// who wants the kitchen to start on one thing while the party is still
  /// deciding can have that without committing the rest of the cart.
  /// The whole round's kitchen copy, printed automatically when it fires.
  ///
  /// One chit per dish, each to the printer its dish goes to: its station's
  /// printer, else this till's (sweep TILL-U2; owner, 2026-12-12). The core
  /// routes them as the per-line button does; a pass that hangs one per
  /// station gets each where it belongs, and each already names its table,
  /// ticket and time, so a chit is self-identifying wherever it ends up.
  ///
  /// SILENT about a missing printer. This runs on every fire, and a shop with
  /// no kitchen printer would otherwise be nagged on every round — the manual
  /// per-line button is where that warning belongs, because there somebody
  /// asked for a chit and deserves to hear it did not happen. A printer that
  /// is there and fails is said, once.
  ///
  /// The core wrote the round's papers down with the round itself, each routed
  /// and with the cart's notes on it: this prints this device's own, once. What
  /// does not come out is offered twenty seconds later, here and on every till
  /// of the shop (`KitchenPapersHost`). A void's cancelled slips print the same
  /// way.
  Future<void> printKitchenWork() async {
    final lost = await printOwnKitchenPapers(
      _bridge,
      ref.read(printerServiceProvider),
    );
    if (lost.isNotEmpty) {
      showToast(
        _tr('printing.failed'),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
  }

  /// Print ONE dish's chit on request — the per-line button in the cart.
  /// Loud where [printKitchenWork] is silent: somebody asked for this one.
  ///
  /// An EXTRA early chit: nothing is marked sent and the round still prints
  /// in full when it fires. The core builds the chit and routes it (the
  /// item's station printer, else the till's); this only delivers it through
  /// the shared chit print path and says how it went.
  Future<void> printKitchenChit(
    CartLineView line, {
    required String? tableId,
    String? tableLabel,
    String? ticketRef,
  }) async {
    final job = kitchenPrintJob('chit', tableId, line.key);
    final printing = ref.read(kitchenPrintingProvider.notifier);
    if (!printing.start(job)) return;
    PrintState result;
    try {
      final chit = await buildCartLineChit(
        _bridge,
        tableId: tableId,
        lineKey: line.key,
        dineIn: ref.read(dineInProvider(tableId)),
        tableLabel: tableLabel,
        ticketRef: ticketRef,
      );
      result = await printCartLineChit(
        _bridge,
        ref.read(printerServiceProvider),
        chit,
      );
    } on Object {
      result = PrintState.failed;
    } finally {
      printing.end(job);
    }
    sayChitPrint(ref.read(appToastProvider.notifier), _bridge, result);
  }

  /// [line]'s recipe card to the kitchen: the printer its chit goes to,
  /// each dish's ingredients for one and its steps. Changes nothing on the
  /// line (its kitchen note stays for the real chit).
  Future<void> printRecipeChit(
    CartLineView line, {
    required String? tableId,
    String? tableLabel,
    String? ticketRef,
  }) async {
    if (kEdition) return;
    final job = kitchenPrintJob('recipe', tableId, line.key);
    final printing = ref.read(kitchenPrintingProvider.notifier);
    if (!printing.start(job)) return;
    PrintState result;
    try {
      final chit = await buildCartLineRecipeChit(
        _bridge,
        tableId: tableId,
        lineKey: line.key,
        dineIn: ref.read(dineInProvider(tableId)),
        tableLabel: tableLabel,
        ticketRef: ticketRef,
      );
      result = await printCartLineChit(
        _bridge,
        ref.read(printerServiceProvider),
        chit,
      );
    } on Object {
      result = PrintState.failed;
    } finally {
      printing.end(job);
    }
    sayChitPrint(
      ref.read(appToastProvider.notifier),
      _bridge,
      result,
      sentKey: 'printing.recipe_sent',
    );
  }

  /// Whether [line] has anything a recipe card would print: its own computed
  /// recipe, its picked options included, or steps on its item; a combo when
  /// any of its dishes does. The core's rule (`cart_line_has_recipe`): a Pepsi
  /// whose only ingredient is its "Diet" choice has one.
  bool lineHasRecipe(CartLineView line) =>
      !kEdition && _bridge.cartLineHasRecipe(line: line);

  /// Void a whole bill. [approval] is the manager's, when the person does
  /// not hold `tickets.void` themselves (`gateTicketVoid`).
  Future<void> voidTicket(
    String ticketId,
    String? reason, {
    ApprovalView? approval,
  }) async {
    try {
      final table = state.openTickets
          .where((t) => t.id == ticketId)
          .firstOrNull
          ?.tableId;
      await _bridge.voidTicket(
        ticketId: ticketId,
        reason: reason,
        approval: approval,
      );
      unawaited(printKitchenWork());
      if (table != null) {
        await _freeTableLocally(table);
        // As in [unseatTable]: nobody is left to eat it.
        await cartOf(table).clear();
      }
      await loadOpenTickets();
      await loadFloor();
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
  }

  /// Take ONE line off an open bill. The table stays occupied and the rest of
  /// the bill stands — this is a plate coming back, not the party leaving.
  Future<void> voidTicketLine(
    String ticketId,
    String itemId,
    String? reason, {
    ApprovalView? approval,
  }) async {
    try {
      await _bridge.voidTicketLine(
        ticketId: ticketId,
        itemId: itemId,
        reason: reason,
        approval: approval,
      );
      unawaited(printKitchenWork());
      // The core overlays the queued void on its own, so this re-read shows
      // the line struck and the bill re-priced whether or not it reached the
      // server.
      await loadOpenTickets();
    } on MadarError catch (e) {
      showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
    }
  }

  /// Run a bridge call whose failure the natives swallow (cache reads,
  /// best-effort refreshes) — returns null instead of surfacing the error. A
  /// transport-class failure nudges the connectivity service (one debounced
  /// probe), so offline is noticed here instead of on a blanket timer.
  Future<T?> _quiet<T>(Future<T> Function() op) async {
    try {
      return await op();
    } on MadarError catch (e) {
      ref.read(tillConnectionProvider.notifier).reportError(e);
      return null;
    }
  }
}

/// THE order surface state — shared by the order screen, the drafts manager,
/// and the open-tickets settle board (a restore/settle on one mutates the
/// same cart/board the others render — the natives' single AppModel).
final orderProvider = NotifierProvider<OrderNotifier, OrderState>(
  OrderNotifier.new,
);
