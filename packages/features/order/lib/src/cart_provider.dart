part of 'order_providers.dart';

// One cart PER CONTEXT: the counter's takeaway cart (`tableId == null`) and
// one for every table. There is no cart "in hand" and nothing to switch —
// the Sell tab reads `cartProvider(null)`, a table's order screen reads
// `cartProvider(tableId)`, and every core call names the context it acts on.
// A screen can therefore never show, fire or park another screen's cart.

const CartMeta _emptyMeta = CartMeta(name: '');

/// [m] with the given fields replaced (pass `null` to clear a field).
CartMeta cartMetaWith(
  CartMeta m, {
  String? name,
  Object? draftId = _unset,
  Object? bookingId = _unset,
  Object? tableLabel = _unset,
  Object? guestName = _unset,
  Object? startedAt = _unset,
  Object? covers = _unset,
  Object? customerId = _unset,
  Object? customerName = _unset,
  Object? dineIn = _unset,
}) => CartMeta(
  orderEpoch: m.orderEpoch,
  name: name ?? m.name,
  draftId: identical(draftId, _unset) ? m.draftId : draftId as String?,
  bookingId: identical(bookingId, _unset) ? m.bookingId : bookingId as String?,
  tableLabel: identical(tableLabel, _unset)
      ? m.tableLabel
      : tableLabel as String?,
  guestName: identical(guestName, _unset) ? m.guestName : guestName as String?,
  startedAt: identical(startedAt, _unset) ? m.startedAt : startedAt as String?,
  covers: identical(covers, _unset) ? m.covers : covers as int?,
  customerId: identical(customerId, _unset)
      ? m.customerId
      : customerId as String?,
  // The name the order took from its customer goes with them: a customer
  // taken off here takes their snapshot too, unless one is given.
  customerName: identical(customerName, _unset)
      ? (identical(customerId, _unset) || customerId == m.customerId
            ? m.customerName
            : null)
      : customerName as String?,
  dineIn: identical(dineIn, _unset) ? m.dineIn : dineIn as bool?,
);

/// One context's cart: its lines, totals, identity (the core's persisted
/// [CartMeta]) and the round it is building.
@immutable
class CartState {
  const CartState({
    required this.tableId,
    this.lines = const [],
    this.totals = _emptyTotals,
    this.meta = _emptyMeta,
    this.activeTicketId,
    this.firedSeq = 0,
    this.isBusy = false,
    this.loaded = false,
    this.dealSuggestions = const [],
    this.appliedDeals = const [],
  });

  /// The context: null = takeaway, else the floor table this cart is for.
  final String? tableId;
  final List<CartLineView> lines;
  final CartTotals totals;

  /// Name, parked-order id, booking, label, guest, started-at, covers — kept
  /// by the core with the lines, so it survives a restart.
  final CartMeta meta;

  /// An explicitly picked bill for this cart's next round (a table-less
  /// bill). A table's cart finds its bill by the table — see [cartTicket].
  final String? activeTicketId;

  /// Bumped every time THIS cart fires or adds a round — a signal the pushed
  /// order screen watches to take itself away.
  final int firedSeq;

  /// A fire/round of this cart is on its way.
  final bool isBusy;

  /// The first read from the core has landed.
  final bool loaded;

  /// The deals this cart qualifies for now, best first — the core's
  /// suggestions, never applied until the teller taps one (C8).
  final List<DealSuggestion> dealSuggestions;

  /// The deals the teller applied on this cart.
  final List<AppliedDealView> appliedDeals;

  bool get isTakeaway => tableId == null;

  /// The live order's free-text name; null when unnamed (or a legacy
  /// "HH:MM" auto-label).
  String? get name {
    final n = meta.name.trim();
    if (n.isEmpty || OrderNotifier.looksLikeTimeLabel(n)) return null;
    return n;
  }

  String? get draftId => meta.draftId;
  String? get bookingId => meta.bookingId;
  String? get startedAt => meta.startedAt;

  /// Total quantity of an item in this cart, across its config variants.
  int qtyForItem(String itemId) =>
      lines.where((l) => l.itemId == itemId).fold(0, (sum, l) => sum + l.qty);

  CartState copyWith({
    List<CartLineView>? lines,
    CartTotals? totals,
    CartMeta? meta,
    Object? activeTicketId = _unset,
    int? firedSeq,
    bool? isBusy,
    bool? loaded,
    List<DealSuggestion>? dealSuggestions,
    List<AppliedDealView>? appliedDeals,
  }) => CartState(
    tableId: tableId,
    lines: lines ?? this.lines,
    totals: totals ?? this.totals,
    meta: meta ?? this.meta,
    activeTicketId: identical(activeTicketId, _unset)
        ? this.activeTicketId
        : activeTicketId as String?,
    firedSeq: firedSeq ?? this.firedSeq,
    isBusy: isBusy ?? this.isBusy,
    loaded: loaded ?? this.loaded,
    dealSuggestions: dealSuggestions ?? this.dealSuggestions,
    appliedDeals: appliedDeals ?? this.appliedDeals,
  );
}

/// Where the line an open edit page was opened on ([key]) is now, and its new
/// count if the cart changed it: the page stays up beside the cart, and a save
/// must not undo what the cart took meanwhile. A line's own dine in / pickup
/// is part of its key, so it may have a new key or have joined its twin; a
/// line taken off keeps its old key, and the core refuses the save.
({String key, int? qty}) followCartLine(
  String key,
  List<CartLineView> before,
  List<CartLineView> after,
) {
  CartLineView? at(List<CartLineView> lines, String key) =>
      lines.where((l) => l.key == key).firstOrNull;
  String picked(String key) => key.replaceFirst(RegExp(r'#(in|out)$'), '');
  final was = at(before, key);
  final now =
      at(after, key) ??
      (was == null
          ? null
          : after
                .where(
                  (l) =>
                      picked(l.key) == picked(key) &&
                      at(before, l.key)?.qty != l.qty,
                )
                .firstOrNull);
  if (now == null) return (key: key, qty: null);
  return (key: now.key, qty: now.qty == was?.qty ? null : now.qty);
}

/// The bill [c]'s next round goes on: the one explicitly picked, else — for
/// a table's cart — the open bill on that table. Keyed on the situation, not
/// the role: a teller adding to a table's bill sees the bill so far too.
TicketView? cartTicket(OrderState s, CartState c) {
  final picked = c.activeTicketId;
  if (picked != null) {
    final t = s.openTickets.where((t) => t.id == picked).firstOrNull;
    if (t != null) return t;
  }
  final table = c.tableId;
  if (table == null) return null;
  return s.openTickets.where((t) => t.tableId == table).firstOrNull;
}

/// Who the order [c] is ringing for names: the bill its round goes on, else
/// the cart. A round carries no customer of its own.
String? cartCustomerId(OrderState s, CartState c) {
  final ticket = cartTicket(s, c);
  return ticket == null ? c.meta.customerId : ticket.customerId;
}

/// The floor's label for [c]'s table (else the one remembered with the
/// cart); null for takeaway.
String? cartTableLabel(OrderState s, CartState c) {
  final id = c.tableId;
  if (id == null) return null;
  return s.floorLayout?.tables.where((t) => t.id == id).firstOrNull?.label ??
      c.meta.tableLabel;
}

/// The party size known for [c]'s table: the bill's own count, else the core's
/// covers on the table, else what was picked at seating. Null for takeaway or
/// when nobody said.
int? cartGuests(OrderState s, CartState c) {
  final ticket = cartTicket(s, c);
  final table = c.tableId;
  final n =
      ticket?.guestCount ??
      (table == null
          ? null
          : s.floorLayout?.tables
                    .where((t) => t.id == table)
                    .firstOrNull
                    ?.covers ??
                s.pendingCovers[table] ??
                c.meta.covers);
  return n == null || n <= 0 ? null : n;
}

/// One context's cart notifier. Every bridge call passes [arg].
class CartNotifier extends Notifier<CartState> {
  CartNotifier(this.arg);

  /// The context (null = takeaway).
  final String? arg;

  MadarBridge get _bridge => ref.read(bridgeProvider);
  OrderNotifier get _order => ref.read(orderProvider.notifier);
  String _tr(String key) => _bridge.tr(key: key);

  @override
  CartState build() {
    // A closed till emptied every cart in the core: start over from it.
    ref.watch(cartsClearedTickProvider);
    // The core has this context's cart already (it persists); read it as
    // soon as anyone looks.
    unawaited(Future.microtask(load));
    return CartState(tableId: arg);
  }

  /// Bumped by every local write; a read that started before one does not
  /// land over it (the first read races the first tap on a fresh cart).
  int _writes = 0;

  /// Back-to-back re-reads `load` made because a write raced it (bounded:
  /// the writes themselves re-read what they changed).
  int _reloads = 0;

  /// Re-read lines, totals and meta from the core.
  Future<void> load() async {
    final seen = _writes;
    // Captured up front: the provider may be disposed across the awaits.
    final order = _order;
    final bridge = _bridge;
    // Staff drinks first: the core re-decides every mark (a settings sync may
    // have taken an item off the pool's list) and says why any had to go.
    _sayStaffDrops(order, bridge);
    final lines = await order._quiet(() => bridge.cartLines(tableId: arg));
    if (!ref.mounted) return;
    final totals = await order._quiet(() => bridge.cartTotals(tableId: arg));
    if (!ref.mounted) return;
    final meta = await order._quiet(() => bridge.cartMeta(tableId: arg));
    if (!ref.mounted) return;
    // A write landed while this read was in flight, so what it read may
    // predate it. Read again rather than dropping the reload: a dropped one
    // left this copy of the meta stale, and the next whole-meta write sent
    // the stale copy back to the core (a resumed order lost its link to its
    // cart and was never completed by its sale).
    if (seen != _writes) {
      if (_reloads++ < 3) await load();
      return;
    }
    _reloads = 0;
    final deals = _readDeals(bridge);
    state = state.copyWith(
      lines: lines ?? state.lines,
      totals: totals ?? state.totals,
      meta: meta ?? state.meta,
      loaded: true,
      dealSuggestions: deals?.$1,
      appliedDeals: deals?.$2,
    );
    _showDineIn();
    await _sayDealDrops(order, bridge);
  }

  /// The core's deal suggestions and applied deals for this cart — local and
  /// synchronous; null when the core could not say (the cart keeps what it
  /// showed).
  (List<DealSuggestion>, List<AppliedDealView>)? _readDeals(
    MadarBridge bridge,
  ) {
    if (kEdition) return null;
    try {
      return (
        bridge.cartDealSuggestions(tableId: arg),
        bridge.cartAppliedDeals(tableId: arg),
      );
    } on Object {
      return null;
    }
  }

  /// Toast why applied deals came off the cart (an edit broke them), in the
  /// core's words — or, with [say] false, hand the words back for a caller
  /// that has its own toast to show (the app shows ONE toast; a second one
  /// in the same frame silently replaces the first). Never a reason to fail
  /// a cart read.
  Future<List<String>> _sayDealDrops(
    OrderNotifier order,
    MadarBridge bridge, {
    bool say = true,
  }) async {
    if (kEdition) return const [];
    try {
      final said = await bridge.takeDealNotices(tableId: arg);
      if (say) {
        for (final why in said) {
          order.showToast(why, tone: ChipTone.warning, seconds: 4);
        }
      }
      return said;
    } on Object {
      return const [];
    }
  }

  /// Toast why staff-drink marks left their lines, in the core's words. Local
  /// and synchronous in the core; never a reason to fail a cart read.
  bool _sayStaffDrops(OrderNotifier order, MadarBridge bridge) {
    if (kEdition) return false;
    try {
      final said = bridge.takeStaffDrinkNotices(tableId: arg);
      for (final why in said) {
        order.showToast(why, tone: ChipTone.warning, seconds: 4);
      }
      return said.isNotEmpty;
    } on Object {
      return false;
    }
  }

  /// This cart is becoming a table's bill (it fires now): its staff-drink
  /// marks go, with a toast saying why. A bill never carries one.
  Future<void> dropStaffMarksForBill() async {
    if (kEdition || !state.lines.any((l) => l.staffDrink != null)) return;
    try {
      _bridge.dropStaffMarksForBill(tableId: arg);
    } on Object {
      return;
    }
    if (!ref.mounted) return;
    // `load` drains the reasons the core kept and toasts them.
    _writes += 1;
    await load();
  }

  /// Change this cart's meta — here and in the core.
  ///
  /// [change] is applied to the core's CURRENT meta, not this notifier's
  /// copy: the copy can be stale (a reload raced, a sign-in kept the old
  /// carts) or never loaded, and writing it back whole erased what the core
  /// held — the customer (no points on the sale), the booking (never seated),
  /// the order's name and real start time. Edits run one at a time so two
  /// of them never read the same meta and drop each other.
  Future<void> updateMeta(CartMeta Function(CartMeta) change) {
    final run = _metaEdits.then((_) async {
      _writes += 1;
      final current =
          await _order._quiet(() => _bridge.cartMeta(tableId: arg)) ??
          state.meta;
      final next = change(current);
      if (ref.mounted) {
        state = state.copyWith(meta: next);
        _showDineIn();
      }
      await _order._quiet(() => _bridge.cartSetMeta(tableId: arg, meta: next));
    });
    _metaEdits = run.catchError((Object _) {});
    return run;
  }

  /// [dineInProvider] (what the switch, Charge and the chits read) says what
  /// the order in this cart says, else the cart's default.
  void _showDineIn() {
    final own = state.meta.dineIn;
    final shown = ref.read(dineInProvider(arg).notifier);
    own == null ? shown.reset() : shown.set(dineIn: own);
  }

  /// The tail of the queued [updateMeta] edits.
  Future<void> _metaEdits = Future.value();

  /// What the last change made the cart forget by emptying it; null when it
  /// did not. The Undo of a removal puts it back.
  CartMeta? _forgotten;

  /// Run a mutation that returns the new lines, then re-read the totals. The
  /// order's identity is stamped on its first line and forgotten once the
  /// cart empties (the booking, guest and covers stay with the table). A cart
  /// that was empty already keeps it: the next sale starts with them.
  /// [hadLines] is for a caller that took a line off the state first.
  ///
  /// Returns why applied deals came off the cart. They are toasted here
  /// unless [sayDeals] is false (the caller then says them with its own).
  ///
  /// Changes run one at a time: a slower earlier answer landed on top of a
  /// later one and took its line off the screen. [op] may not call this.
  Future<List<String>> _apply(
    Future<List<CartLineView>> Function() op, {
    bool sayDeals = true,
    bool? hadLines,
  }) {
    final run = _changes.then<List<String>>(
      (_) => ref.mounted
          ? _change(op, sayDeals: sayDeals, hadLines: hadLines)
          : const <String>[],
    );
    _changes = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// The tail of the queued [_apply] changes.
  Future<void> _changes = Future.value();

  Future<List<String>> _change(
    Future<List<CartLineView>> Function() op, {
    required bool sayDeals,
    required bool? hadLines,
  }) async {
    _writes += 1;
    _forgotten = null;
    final had = hadLines ?? state.lines.isNotEmpty;
    var dropped = const <String>[];
    try {
      var lines = await op();
      // A change may have cost a staff drink its mark (the core says why);
      // the lines it handed back are then already stale.
      if (_sayStaffDrops(_order, _bridge)) {
        lines = await _bridge.cartLines(tableId: arg);
      }
      final totals =
          await _order._quiet(() => _bridge.cartTotals(tableId: arg)) ??
          _emptyTotals;
      if (!ref.mounted) return dropped;
      final meta = state.meta;
      final deals = _readDeals(_bridge);
      state = state.copyWith(
        lines: lines,
        totals: totals,
        dealSuggestions: deals?.$1,
        appliedDeals: deals?.$2,
      );
      dropped = await _sayDealDrops(_order, _bridge, say: sayDeals);
      if (!ref.mounted) return dropped;
      if (had &&
          lines.isEmpty &&
          (meta.name.isNotEmpty ||
              meta.draftId != null ||
              meta.customerId != null ||
              meta.startedAt != null ||
              meta.dineIn != null)) {
        await updateMeta((m) {
          _forgotten = m;
          return cartMetaWith(
            m,
            name: '',
            draftId: null,
            startedAt: null,
            customerId: null,
            customerName: null,
            dineIn: null,
          );
        });
        // The last line of a resumed order went: the core handed the order
        // back to the strip — re-read it, or it stays hidden (looks lost).
        if (meta.draftId != null && ref.mounted) {
          await Future.wait([_order.loadDrafts(), _order.loadFloor()]);
        }
      } else if (lines.isNotEmpty && meta.startedAt == null) {
        // Only if the core has no start either: a stale copy saying "none"
        // must not restart an order that has been running for an hour.
        await updateMeta(
          (m) => m.startedAt == null
              ? cartMetaWith(
                  m,
                  startedAt: serverNow(
                    ref.read(tillConnectionProvider),
                  ).toUtc().toIso8601String(),
                )
              : m,
        );
      }
    } on MadarError catch (e) {
      _order._fail(e);
    }
    return dropped;
  }

  /// Add one unit of [item] — the core merges into the matching line.
  Future<void> add(MenuItemView item) => _apply(
    () => _bridge.cartAdd(
      tableId: arg,
      itemId: item.id,
      name: item.name,
      unitPriceMinor: item.basePriceMinor,
    ),
  );

  /// Add (or, in edit mode, replace) a configured line — one core call, so a
  /// refused edit keeps the original. Returns whether the cart took it.
  Future<bool> addConfigured({
    required String itemId,
    required List<AddonSelection> addons,
    required List<String> optionalIds,
    required int qty,
    List<DoseSelection> doses = const [],
    String? sizeLabel,
    String? notes,
    String? replaceLineKey,
  }) async {
    var ok = true;
    try {
      if (replaceLineKey != null) {
        await _bridge.cartReplaceConfigured(
          tableId: arg,
          lineKey: replaceLineKey,
          itemId: itemId,
          sizeLabel: sizeLabel,
          addons: addons,
          doses: doses,
          optionalFieldIds: optionalIds,
          qty: qty,
          notes: notes,
        );
      } else {
        await _bridge.cartAddConfigured(
          tableId: arg,
          itemId: itemId,
          sizeLabel: sizeLabel,
          addons: addons,
          doses: doses,
          optionalFieldIds: optionalIds,
          qty: qty,
          notes: notes,
        );
      }
    } on MadarError catch (e) {
      ok = false;
      _order._fail(e);
    }
    await _apply(() => _bridge.cartLines(tableId: arg));
    return ok;
  }

  Future<void> setQty(String lineKey, int qty) async {
    final resumed = _resumedName();
    await _apply(
      () => _bridge.cartSetQty(tableId: arg, itemId: lineKey, qty: qty),
    );
    if (resumed != null && ref.mounted && state.lines.isEmpty) {
      _order.showToast(
        _backToParked(resumed),
        tone: ChipTone.warning,
        icon: 'pause-circle',
        seconds: 4,
      );
    }
  }

  /// The name the strip gives the parked order this cart was resumed from,
  /// or null when it came from none.
  String? _resumedName() {
    if (state.meta.draftId == null) return null;
    final name = state.meta.name.trim();
    return name.isEmpty || OrderNotifier.looksLikeTimeLabel(name)
        ? _tr('drafts.this_order')
        : name;
  }

  /// Taking the last line off a resumed order hands it back as it was
  /// parked (the core's queue rule 9): it is on the strip again, and the
  /// teller is told so — an Undo here would restore nothing.
  String _backToParked(String name) =>
      _tr('drafts.back_to_parked').replaceAll('{name}', name);

  /// One line's own dine in (true) / pickup (false); null lets it go the
  /// cart's way again. The core re-keys the line.
  Future<void> setLineDineIn(String lineKey, {required bool? dineIn}) => _apply(
    () => _bridge.cartSetLineDineIn(
      tableId: arg,
      lineKey: lineKey,
      dineIn: dineIn,
    ),
  );

  /// The cart's own switch was flipped: the order goes that way, and every
  /// line with it. Kept with the order, so it parks and comes back with it;
  /// the cart's default is kept as null.
  Future<void> setDineIn({required bool dineIn}) async {
    await updateMeta(
      (m) => cartMetaWith(m, dineIn: dineIn == (arg != null) ? null : dineIn),
    );
    await _apply(() => _bridge.cartClearLineModes(tableId: arg));
  }

  /// Add a combo (or, when [replaceLineKey] names a cart line, replace that line with
  /// it — an edited combo, or "make it a meal"). One core call, so a refused
  /// save keeps the cart as it was; the refusal is the core's sentence, on
  /// the toast. Returns whether the cart took it.
  Future<bool> saveCombo({
    required String comboId,
    required List<ComboPickInput> picks,
    required int qty,
    String? notes,
    String? replaceLineKey,
  }) async {
    if (kEdition) return false;
    var ok = true;
    await _apply(() async {
      try {
        if (replaceLineKey != null) {
          return await _bridge.cartReplaceCombo(
            tableId: arg,
            lineKey: replaceLineKey,
            comboId: comboId,
            picks: picks,
            qty: qty,
            notes: notes,
          );
        }
        return await _bridge.cartAddCombo(
          tableId: arg,
          comboId: comboId,
          picks: picks,
          qty: qty,
          notes: notes,
        );
      } on MadarError catch (e) {
        ok = false;
        _refused(e);
        return await _bridge.cartLines(tableId: arg);
      }
    });
    return ok;
  }

  /// Apply a suggested deal — the teller's tap (C8). A refusal (no
  /// permission, or the cart moved on) is the core's sentence on the toast.
  Future<void> applyDeal(String dealId) => _apply(() async {
    if (kEdition) return state.lines;
    try {
      return await _bridge.cartApplyDeal(tableId: arg, dealId: dealId);
    } on MadarError catch (e) {
      _refused(e);
      return await _bridge.cartLines(tableId: arg);
    }
  });

  /// Take an applied deal off the cart.
  Future<void> removeDeal(String applicationId) => _apply(
    () => kEdition
        ? Future.value(state.lines)
        : _bridge.cartRemoveDeal(tableId: arg, applicationId: applicationId),
  );

  void _refused(MadarError e) => _order.showToast(
    _bridge.humanMessage(e),
    tone: ChipTone.danger,
    icon: 'xmark.circle',
  );

  /// Swipe-to-delete: the row leaves the state SYNCHRONOUSLY (a rebuild in
  /// the await window with the dismissed Dismissible still in the tree
  /// throws), then the core reconciles and an Undo toast is offered.
  Future<void> swipeRemove(CartLineView line) async {
    _writes += 1;
    state = state.copyWith(
      lines: state.lines.where((l) => l.key != line.key).toList(),
    );
    // The removal's own toast carries why a deal came off with it: toasted
    // separately, the second toast replaced the first in the same frame and
    // the deal left the cart without a word.
    final resumed = _resumedName();
    final dropped = await _apply(
      () => _bridge.cartRemove(tableId: arg, itemId: line.key),
      sayDeals: false,
      hadLines: true,
    );
    final forgotten = _forgotten;
    // The last line of a resumed order: the order went back to the strip as
    // it was parked, so there is nothing to undo into this cart (the core
    // forgets the stash — restoring it would ring the order twice).
    final handedBack = resumed != null && ref.mounted && state.lines.isEmpty;
    _order.showToast(
      [
        '${_tr('order.removed')} ${line.name}',
        ...dropped,
        if (handedBack) _backToParked(resumed),
      ].join(' · '),
      tone: dropped.isEmpty && !handedBack
          ? ChipTone.neutral
          : ChipTone.warning,
      actionLabel: handedBack ? null : _tr('order.undo'),
      action: handedBack ? null : () => unawaited(undoRemove(forgotten)),
      seconds: dropped.isEmpty && !handedBack ? 4 : 6,
      icon: handedBack ? 'pause-circle' : 'trash',
    );
  }

  /// Put the removed line back, and with it who the order was for when the
  /// removal had emptied the cart ([forgotten]): never onto an order started
  /// in it since.
  Future<void> undoRemove([CartMeta? forgotten]) async {
    final untouched = state.lines.isEmpty;
    await _apply(() => _bridge.cartRestoreRemoved(tableId: arg));
    if (forgotten == null || !untouched) return;
    if (!ref.mounted || state.lines.isEmpty) return;
    await updateMeta(
      (m) =>
          sameCartOrder(m, forgotten) && m.customerId == null && m.name.isEmpty
          ? cartMetaWith(
              m,
              name: forgotten.name,
              startedAt: forgotten.startedAt,
              customerId: forgotten.customerId,
              customerName: forgotten.customerName,
              dineIn: m.dineIn ?? forgotten.dineIn,
            )
          : m,
    );
  }

  /// Empty this cart (its meta goes with it, in the core). A cart resumed
  /// from a parked order hands that order back as it was parked: it is on
  /// the strip again, and the strip is re-read so it shows (it stayed hidden
  /// until the next sync, and looked lost).
  Future<void> clear() async {
    final resumed = _resumedName();
    await _order._quiet(() async {
      await _bridge.cartClear(tableId: arg);
      return true;
    });
    await load();
    if (resumed == null || !ref.mounted) return;
    await Future.wait([_order.loadDrafts(), _order.loadFloor()]);
    _order.showToast(
      _backToParked(resumed),
      tone: ChipTone.warning,
      icon: 'pause-circle',
      seconds: 4,
    );
  }

  /// Rename the live order (empty clears back to the time label).
  Future<void> setName(String? name) =>
      updateMeta((m) => cartMetaWith(m, name: name?.trim() ?? ''));

  /// The customer this order is for (null takes them off). Picking one fills
  /// the order's name — the snapshot the bill and the receipt carry — while a
  /// typed name stays free text and never makes a customer. Taking them off
  /// ([removeCustomer]) leaves nothing of them. Both run in line with the
  /// other meta edits.
  Future<void> setCustomer(CustomerView? customer) {
    if (customer == null) return removeCustomer();
    final run = _metaEdits.then((_) async {
      _writes += 1;
      final next = await _order._quiet(
        () => _bridge.cartSetCustomer(
          tableId: arg,
          customerId: customer.id,
          customerName: customer.name,
        ),
      );
      if (next != null && ref.mounted) state = state.copyWith(meta: next);
    });
    _metaEdits = run.catchError((Object _) {});
    return run;
  }

  /// Take the customer off this cart: the one removal every path uses
  /// (`takeCustomerOffCart`). The core drops them and the order name their
  /// pick gave it; a tapped customer leaves the tap queue too. Null when the
  /// core refused (the refusal is said; nothing changed).
  Future<CartCustomerRemoval?> removeCustomer() {
    final queue = ref.read(tapQueueProvider.notifier);
    final run = _metaEdits.then((_) async {
      _writes += 1;
      final CartCustomerRemoval removal;
      try {
        removal = await takeCustomerOffCart(_bridge, queue, arg);
      } on MadarError catch (e) {
        if (ref.mounted) _order._fail(e);
        return null;
      }
      if (ref.mounted) state = state.copyWith(meta: removal.after);
      return removal;
    });
    _metaEdits = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// Pick (or clear) the bill this cart's next round goes on.
  void selectTicket(String? id) => state = state.copyWith(activeTicketId: id);

  // ── park ─────────────────────────────────────────────────────────────────

  /// Park this cart as a held order (on its own table, if it has one).
  Future<void> hold() => _order._heldOnce(() async {
    await _hold(onto: arg);
  });

  /// Park this cart so another order can start in it. False when its lines are
  /// still here (refused, or another park or resume was already running, which
  /// the hold joins): said, because they must never become the next one's.
  Future<bool> parkForNext() async {
    if (state.lines.isEmpty) return true;
    final name = state.meta.name.trim();
    await hold();
    if (state.lines.isEmpty) return true;
    _order.showToast(
      _tr(
        'customers.park_first',
      ).replaceAll('{name}', name.isEmpty ? _tr('drafts.this_order') : name),
      tone: ChipTone.warning,
      icon: 'exclamationmark.circle',
      seconds: 6,
    );
    return false;
  }

  /// Park this cart ON [onto] (null = the counter) — the strip's "Assign
  /// table". Says where it landed.
  Future<void> holdOn(String? onto, String? label) =>
      _order._heldOnce(() async {
        if (state.lines.isEmpty) return;
        final ok = await _hold(onto: onto);
        if (ok && onto != null) {
          _order.showToast(
            _tr('drafts.on_table').replaceAll('{table}', label ?? ''),
            tone: ChipTone.success,
            icon: 'checkmark.circle',
          );
        }
      });

  /// Whether the order parked where it was asked to (false on a lost table
  /// race or a refusal — both already told the teller).
  Future<bool> _hold({required String? onto}) async {
    if (state.lines.isEmpty) return false;
    final bool conflict;
    try {
      conflict = await _bridge.holdCartOnTable(
        tableId: arg,
        // The draft keeps the ORDER's identity: its name, the id it was
        // restored from, and its first-item stamp.
        name: state.meta.name,
        draftId: state.meta.draftId,
        startedAt: state.meta.startedAt,
        ontoTableId: onto,
      );
    } on MadarError catch (e) {
      _order.showToast(
        _bridge.humanMessage(e),
        tone: ChipTone.danger,
        icon: 'xmark.circle',
      );
      return false;
    }
    if (conflict) {
      _order.showToast(
        _tr('tables.taken'),
        tone: ChipTone.warning,
        icon: 'table',
      );
    }
    await load();
    await Future.wait([_order.loadDrafts(), _order.loadFloor()]);
    return !conflict;
  }

  // ── fire / round ─────────────────────────────────────────────────────────

  /// Fire this cart as a NEW ticket, or add it as a ROUND to its bill. The
  /// kitchen's copy prints on its own.
  Future<bool> fireOrAddRound({String? notes, int? guestCount}) async {
    // A second tap while the first fire is on its way is not a second round.
    if (state.isBusy || state.lines.isEmpty) return false;
    final order = ref.read(orderProvider);
    final ticket = cartTicket(order, state);
    final label = cartTableLabel(order, state);
    // Captured BEFORE the fire: a successful one clears the cart.
    final round = List<CartLineView>.unmodifiable(state.lines);
    state = state.copyWith(isBusy: true);
    final orderNote =
        notes ?? await _note(() => _bridge.cartNote(tableId: arg));
    final kitchenNote = kEdition
        ? null
        : await _note(() => _bridge.cartKitchenNote(tableId: arg));
    var ok = false;
    try {
      if (ticket != null) {
        await _bridge.addTicketRound(tableId: arg, ticketId: ticket.id);
        _order.showToast(
          _tr('waiter.fired'),
          tone: ChipTone.success,
          icon: 'checkmark.circle',
        );
      } else {
        final fired = await _bridge.fireTicket(
          tableId: arg,
          // A table-less bill carries the name it was started under.
          customerName: state.name ?? state.meta.guestName,
          notes: notes,
          // The covers picked at seating, if nobody said otherwise since.
          guestCount: guestCount ?? _order.coversOn(arg) ?? state.meta.covers,
          // The booking this order seats, if "Seat this party" was tapped.
          bookingId: state.meta.bookingId,
          // The customer picked for this order, if one was.
          customerId: state.meta.customerId,
        );
        _order._dropPendingCovers(arg);
        _order.showToast(
          fired.queuedOffline
              ? '${_tr('waiter.fired')} · ${_tr('waiter.queued')}'
              : _tr('waiter.fired'),
          tone: ChipTone.success,
          icon: 'checkmark.circle',
        );
      }
      ok = true;
    } on MadarError catch (e) {
      _order._fail(e);
    } finally {
      if (ref.mounted) state = state.copyWith(isBusy: false);
    }
    if (!ok || !ref.mounted) return false;
    await Future.wait([load(), _order.loadOpenTickets()]);
    unawaited(
      _order.printRound(
        round,
        tableLabel: label,
        ticketRef: ticket?.ticketRef,
        orderNote: orderNote,
        kitchenNote: kitchenNote,
      ),
    );
    state = state.copyWith(activeTicketId: null, firedSeq: state.firedSeq + 1);
    _order._refreshShell();
    return true;
  }

  /// One of the cart's notes, for the round's chits. One that cannot be read
  /// never stops the round.
  Future<String?> _note(Future<String?> Function() read) async {
    try {
      return await read();
    } on Object {
      return null;
    }
  }

  /// This cart just CHECKED OUT through Charge — close the loop: the held
  /// order it was resumed from completes, and a table sale leaves its table
  /// needing a bus (and asks once).
  Future<void> onOrderSettled(String? draftId) async {
    final table = arg;
    final label = cartTableLabel(ref.read(orderProvider), state);
    if (draftId != null) {
      await _order._quiet(() async {
        await _bridge.completeDraft(id: draftId);
        return true;
      });
    }
    if (table != null) {
      await _order._busTableLocally(table);
      _order._askToClear(table, label);
    }
    await Future.wait([
      load(),
      _order.loadTillStats(),
      _order.loadDrafts(),
      _order.loadFloor(),
    ]);
  }
}

/// THE carts, one per context: `cartProvider(null)` is takeaway,
/// `cartProvider(tableId)` that table's own.
final NotifierProviderFamily<CartNotifier, CartState, String?> cartProvider =
    NotifierProvider.family<CartNotifier, CartState, String?>(CartNotifier.new);
