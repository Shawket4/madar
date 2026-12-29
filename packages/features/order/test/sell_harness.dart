// A copy of redesign_render_test.dart's fixtures and harness, for the Sell
// redesign matrix (sell_render_test.dart) — with the app's Locale installed so
// money and dates format in Arabic exactly as they do on a device.
part of 'sell_render_test.dart';

const _render = bool.fromEnvironment('MADAR_RENDER');

/// The iPad, landscape — the primary target.
const Size _ipad = Size(1194, 834);

/// A phone — the real fallback.
const Size _phone = Size(390, 844);

// ── fixtures ───────────────────────────────────────────────────────────────

MenuItemView _item(
  String id,
  String name,
  int price, {
  String cat = 'hot',
  List<ItemSizeView> sizes = const [],
}) => MenuItemView(
  kind: 'item',
  id: id,
  name: name,
  categoryId: cat,
  basePriceMinor: price,
  isActive: true,
  allowedAddonIds: const [],
  sizes: sizes,
  addonSlots: const [],
  optionalFields: const [],
  recipes: const [],
  recipeSteps: const [],
);

final _items = <MenuItemView>[
  _item('espresso', 'Espresso', 3500),
  _item('latte', 'Latte', 4500),
  _item('flat', 'Flat white', 5000),
  // Two sizes: the teller always picks one (owner, 2026-10-08).
  _item(
    'mocha',
    'Mocha',
    5500,
    sizes: const [
      ItemSizeView(id: 'ms', label: 'Small', priceMinor: 5500, isActive: true),
      ItemSizeView(id: 'ml', label: 'Large', priceMinor: 6500, isActive: true),
    ],
  ),
  _item('cappuccino', 'Cappuccino', 4800),
  _item('americano', 'Americano', 4000),
  _item('iced-latte', 'Iced latte', 5000, cat: 'cold'),
  _item('lemonade', 'Fresh lemonade', 4000, cat: 'cold'),
  _item('cake', 'Chocolate cake', 6000, cat: 'food'),
  _item('croissant', 'Croissant', 3000, cat: 'food'),
  _item('sandwich', 'Club sandwich', 8500, cat: 'food'),
  _item('salad', 'Caesar salad', 7500, cat: 'food'),
];

const _categories = <CategoryView>[
  CategoryView(
    id: 'hot',
    name: 'Hot',
    isActive: true,
    displayOrder: 0,
    imageSource: 'none',
  ),
  CategoryView(
    id: 'cold',
    name: 'Cold',
    isActive: true,
    displayOrder: 0,
    imageSource: 'none',
  ),
  CategoryView(
    id: 'food',
    name: 'Food',
    isActive: true,
    displayOrder: 0,
    imageSource: 'none',
  ),
];

CartLineView _cartLine(String id, String name, int price, int qty) =>
    CartLineView(
      dealCutMinor: 0,
      kind: 'item',
      parts: const [],
      key: 'k-$id',
      itemId: id,
      name: name,
      addons: const [],
      optionals: const [],
      unitPriceMinor: price,
      qty: qty,
      lineTotalMinor: price * qty,
    );

final _cart = <CartLineView>[
  _cartLine('espresso', 'Espresso', 3500, 1),
  _cartLine('flat', 'Flat white', 5000, 2),
];

const _totals = CartTotals(
  itemCount: 3,
  subtotalMinor: 13500,
  discountMinor: 0,
  taxMinor: 1890,
  serviceChargeMinor: 0,
  totalMinor: 15390,
);

/// The receipt of the cart above, rung up for its exact total: sale #1043
/// online, or the client key while it waits in the outbox.
ReceiptView _saleReceipt({required bool queued}) => ReceiptView(
  deals: const [],
  payments: const [],
  localOrderId: '8f2a4c1e-queued',
  orderNumber: queued ? null : 1043,
  isVoided: false,
  lines: const [],
  paymentLabel: 'Cash',
  subtotalMinor: 13500,
  discountMinor: 0,
  taxMinor: 1890,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 15390,
  tipMinor: 0,
  amountTenderedMinor: 15390,
  changeMinor: 0,
  isCash: true,
  isDelivery: false,
  queuedOffline: queued,
  createdAt: '2026-09-12T15:30:00Z',
  displayNumber: '',
  serviceChargeWaivedMinor: 0,
  taxInclusive: false,
  taxRate: 0.14,
);

TicketLineView _line(
  String name,
  int qty,
  int minor,
  int round,
  String at, {
  bool voided = false,
  List<String> mods = const [],
}) => TicketLineView(
  isCombo: false,
  id: '$name-$round',
  menuItemId: name.toLowerCase(),
  name: name,
  qty: qty,
  modifiers: mods,
  lineTotalMinor: minor,
  voided: voided,
  roundNumber: round,
  roundFiredAt: at,
);

String _ago(int minutes) => DateTime.now()
    .toUtc()
    .subtract(Duration(minutes: minutes))
    .toIso8601String();

final _tickets = <TicketView>[
  TicketView(
    id: 'tk-1',
    ticketRef: 'T-0412',
    tableId: 't2',
    status: 'ready',
    ready: true,
    guestCount: 4,
    customerName: 'Omar',
    waiterName: 'Sara',
    subtotalMinor: 17500,
    // The server's own figures: 175 of food, 14% on top.
    bill: const TicketBillView(
      subtotalMinor: 17500,
      discountMinor: 0,
      serviceChargeMinor: 0,
      taxMinor: 2450,
      totalMinor: 19950,
      taxRate: 0.14,
      serviceChargeRate: 0,
      taxInclusive: false,
      serviceChargeTaxable: true,
      serviceChargeWaivedMinor: 0,
    ),
    openedAt: _ago(42),
    queuedOffline: false,
    lines: [
      _line('Latte', 2, 9000, 1, _ago(42), mods: const ['Oat milk']),
      _line('Cake', 1, 6000, 1, _ago(42), voided: true),
      _line('Espresso', 1, 3500, 2, _ago(24)),
      _line('Flat white', 1, 5000, 2, _ago(24)),
    ],
  ),
  TicketView(
    id: 'tk-2',
    ticketRef: 'T-0413',
    tableId: 't5',
    status: 'open',
    ready: false,
    guestCount: 2,
    waiterName: 'Hany',
    subtotalMinor: 14500,
    openedAt: _ago(18),
    queuedOffline: false,
    lines: [
      _line('Club sandwich', 1, 8500, 1, _ago(18)),
      _line('Iced latte', 1, 5000, 1, _ago(18)),
      _line('Croissant', 1, 1000, 1, _ago(18)),
    ],
  ),
  TicketView(
    id: 'tk-3',
    ticketRef: 'T-0414',
    status: 'queued',
    ready: false,
    customerName: 'Karim',
    waiterName: 'Sara',
    subtotalMinor: 6000,
    openedAt: _ago(5),
    queuedOffline: true,
    lines: const [],
  ),
];

FloorTableStateView _table({
  required String id,
  required String label,
  required double x,
  required double y,
  String status = 'free',
  int seats = 4,
  String shape = 'rect',
  String? bookingId,
  String? bookingGuest,
}) => FloorTableStateView(
  id: id,
  sectionId: 'sec-in',
  label: label,
  seats: seats,
  shape: shape,
  status: status,
  posX: x,
  posY: y,
  width: 90,
  height: 90,
  rotation: 0,
  heldLockedByOther: false,
  heldSince: status == 'seated' ? _ago(12) : null,
  bookingId: bookingId,
  bookingGuest: bookingGuest,
  bookingParty: bookingId == null ? null : 4,
  bookingStatus: bookingId == null ? null : 'confirmed',
  bookingStartsAt: bookingId == null ? null : _ago(-30),
  bookingHeldFrom: bookingId == null ? null : _ago(5),
);

final _layout = FloorLayoutView(
  sections: const [
    FloorSectionInfo(
      id: 'sec-in',
      name: 'Inside',
      ordering: 0,
      canvasW: 900,
      canvasH: 620,
    ),
    FloorSectionInfo(
      id: 'sec-out',
      name: 'Terrace',
      ordering: 1,
      canvasW: 600,
      canvasH: 400,
    ),
  ],
  tables: [
    _table(id: 't1', label: 'T1', x: 40, y: 40, status: 'seated'),
    _table(id: 't2', label: 'T2', x: 200, y: 40, status: 'seated'),
    _table(id: 't3', label: 'T3', x: 360, y: 40, status: 'dirty'),
    _table(id: 't4', label: 'T4', x: 520, y: 40, seats: 2, shape: 'circle'),
    _table(id: 't5', label: 'T5', x: 40, y: 210, status: 'seated', seats: 6),
    _table(id: 't6', label: 'T6', x: 200, y: 210),
    _table(id: 't7', label: 'T7', x: 360, y: 210, seats: 2, shape: 'circle'),
    _table(
      id: 't9',
      label: 'T9',
      x: 520,
      y: 210,
      bookingId: 'b1',
      bookingGuest: 'Omar',
    ),
  ],
);

const _drafts = <DraftView>[
  DraftView(
    id: 'd1',
    name: 'Ahmed',
    itemCount: 2,
    totalMinor: 9000,
    createdAt: '2026-09-12T18:40:00Z',
    lockedByOther: false,
    byOther: false,
  ),
];

/// Fixture words for the keys the fake bridge is asked for. English for the
/// core's existing keys; the new vocabulary comes through the package's own
/// fallback table, which is what a real device would show today too.
const _en = {
  'tables.title': 'Tables',
  'tables.seated': 'Seated',
  'tables.free': 'Free',
  'tables.needs_clearing': 'Needs clearing',
  'tables.reserved': 'Reserved',
  'tables.arrivals': 'Arrivals',
  'tables.waitlist': 'Waitlist',
  'tables.view_list': 'List',
  'tables.view_plan': 'Plan',
  'tables.seats': 'seats',
  'tables.guests': 'guests',
  'tables.round': 'Round',
  'tables.add_round': 'Add a round',
  'tables.move': 'Move to another table',
  'tables.bill_pending': 'The first round has not synced yet',
  'tables.no_section': 'No section',
  'tables.swap_pick': 'Tap the other table',
  'ticket.status.ready': 'Ready',
  'order.all': 'All',
  'order.search': 'Search items',
  'order.subtotal': 'Subtotal',
  'order.total': 'Total',
  'order.tax': 'Tax',
  'order.discount': 'Discount',
  'order.service_charge': 'Service',
  'charge.vat_included': 'VAT included',
  'order.clear': 'Clear',
  'order.cart_empty': 'Your cart is empty.',
  'waiter.items': 'items',
  'waiter.need_shift': 'Open a shift to settle',
  'waiter.no_tickets': 'No open tickets',
  'chrome.more': 'More',
  'setup.continue': 'Continue',
  // The Sell / Floor / Bill vocabulary — once served by the package's
  // own fallback table, which is gone; the core carries these keys now.
  'sell.takeaway': 'Pickup',
  'sell.parked': 'Parked',
  'sell.park': 'Park',
  'sell.parked_empty': 'Nothing parked',
  'sell.this_round': 'This round',
  'sell.on_the_bill': 'On the bill',
  'sell.round_total': 'Round',
  'sell.bill_so_far': 'Bill so far (before tax)',
  'sell.charge': 'Charge',
  'sell.fire': 'Fire',
  'sell.table_required': 'Seat a table first',
  'sell.guest_name': 'Guest name',
  'sell.round_n': 'Round',
  'floor.title': 'Floor',
  'floor.seat': 'Seat',
  'floor.party_size': 'Party size',
  'floor.take_order': 'Take an order',
  'floor.unseat': 'Unseat (party left)',
  'floor.cleared': 'Cleared',
  'floor.seat_booking_here': 'Seat a booking here',
  'floor.walk_in_here': 'Walk-in here',
  'floor.no_bill_yet': 'No bill yet',
  'bill.title': 'Bill',
  'bill.void_bill': 'Void bill',
  'bill.gone': 'This bill was closed on another till',
  'bill.ready': 'Ready',
  'bill.queued': 'Queued',
  'bill.voided': 'Voided',
  'bills.title': 'Bills',
  'bills.mine': 'Mine',
  'bills.others': 'Others',
  'bills.new_bill': 'New bill',
};

const _ar = {
  'tables.seated': 'مشغولة',
  'tables.free': 'متاحة',
  'tables.needs_clearing': 'تحتاج تنظيفًا',
  'tables.reserved': 'محجوزة',
  'tables.seats': 'مقاعد',
  'tables.guests': 'ضيوف',
  'tables.round': 'جولة',
  'tables.add_round': 'إضافة جولة',
  'tables.move': 'نقل إلى طاولة أخرى',
  'order.subtotal': 'المجموع الفرعي',
  'order.total': 'الإجمالي',
  'order.tax': 'الضريبة',
  'order.discount': 'الخصم',
  'order.service_charge': 'الخدمة',
  'charge.vat_included': 'شامل ضريبة القيمة المضافة',
  'order.all': 'الكل',
  'order.search': 'ابحث عن صنف',
  'waiter.items': 'أصناف',
  'waiter.need_shift': 'افتح وردية للتحصيل',
  'chrome.more': 'المزيد',
  'sell.takeaway': 'استلام',
  'sell.parked': 'مركونة',
  'sell.park': 'اركن الطلب',
  'sell.parked_empty': 'لا طلبات مركونة',
  'sell.this_round': 'هذه الجولة',
  'sell.on_the_bill': 'على الفاتورة',
  'sell.round_total': 'الجولة',
  'sell.bill_so_far': 'الفاتورة حتى الآن (قبل الضريبة)',
  'sell.charge': 'تحصيل',
  'sell.fire': 'أرسل',
  'sell.table_required': 'أجلس على طاولة أولًا',
  'sell.guest_name': 'اسم الضيف',
  'sell.round_n': 'جولة',
  'floor.title': 'الصالة',
  'floor.seat': 'إجلاس',
  'floor.party_size': 'عدد الأفراد',
  'floor.take_order': 'خذ الطلب',
  'floor.unseat': 'إلغاء الإجلاس (غادروا)',
  'floor.cleared': 'تم التنظيف',
  'floor.seat_booking_here': 'أجلس حجزًا هنا',
  'floor.walk_in_here': 'زبون عابر هنا',
  'floor.no_bill_yet': 'لا فاتورة بعد',
  'bill.title': 'الفاتورة',
  'bill.void_bill': 'إلغاء الفاتورة',
  'bill.gone': 'أُغلقت هذه الفاتورة على جهاز آخر',
  'bill.ready': 'جاهز',
  'bill.queued': 'في الانتظار',
  'bill.voided': 'ملغى',
  'bills.title': 'الفواتير',
  'bills.mine': 'فواتيري',
  'bills.others': 'الآخرون',
  'bills.new_bill': 'فاتورة جديدة',
};

class _FakeBridge implements MadarBridge {
  _FakeBridge({
    this.rtl = false,
    this.tillOpen = true,
    List<DraftView>? drafts,
    this.totals = _totals,
    this.discount = const CartDiscountView(kind: '', offMinor: 0),
    this.pick = kTellerPickOff,
  }) : role = 'teller',
       drafts = drafts ?? _drafts;

  /// The order flow: off (no strip) unless a scene switches it on and gives
  /// it orders that wait.
  bool flowOn = false;
  List<FlowUnitView> flowUnits = const [];

  /// "Who's serving?": off unless a scene says the branch asks.
  final TellerPick pick;

  /// What the core sums the cart to (the cart-layout scenes carry a
  /// discount and four lines).
  CartTotals totals;

  /// The discount the core holds on the cart.
  CartDiscountView discount;

  /// The order's note, as the core keeps it (null = none).
  String? orderNote = 'Birthday — bring the cake last';

  final String role;

  /// The parked orders the strip lists.
  final List<DraftView> drafts;

  /// Mutable: `setLocale` flips it, so a test can switch language mid-flight.
  bool rtl;
  final bool tillOpen;

  /// The table each park landed on, in order — null means the counter.
  final List<String?> parked = [];

  /// How many times the menu was read from the core.
  int menuReads = 0;

  /// The categories the core lists (a scene gives them pictures).
  List<CategoryView> categories = _categories;

  /// The catalogue art the core holds, by kind: SVG text. A kind that is
  /// not here is one this build does not hold (the core answers null).
  Map<String, String> art = const {};

  /// The combined categories the core shows (none unless a test sets them):
  /// the row puts them before [categories].
  List<CombinedCategoryView> combined = const [];

  /// The tables parked orders were moved to.
  final List<String?> assigned = [];

  /// A combo on the menu ("Lunch deal": one main, a croissant or a cake) and
  /// a meal offer on every item — the legacy panel's combo flows.
  bool withCombo = false;

  /// The combo has nothing to choose: the core hands back its one-tap draft.
  bool comboOneTap = false;

  /// Every combo the Sell screen asked for a one-tap draft.
  final List<String> oneTapAsked = [];

  /// The size each configured add was asked for.
  final List<String?> addedSizes = [];

  /// The core offers the staff-drink action on every counter line.
  bool staffOffered = false;

  /// Each "Make it a meal": 'item' (from a fresh item) or 'line' (a cart line).
  final List<String> mealDrafts = [];

  int _comboSeq = 0;

  /// The parked orders discarded, by id.
  final List<String> discarded = [];

  /// How many times a cart was emptied.
  int cleared = 0;

  /// The core's carts, one per context (`null` = takeaway) — the fake keeps
  /// them apart exactly the way the core does. There is no active context:
  /// every call names its own.
  final Map<String?, List<CartLineView>> carts = {null: List.of(_cart)};

  /// Each context's meta, as the core persists it.
  final Map<String?, CartMeta> metas = {};

  /// Tables seated during the test — the floor reads them back seated.
  final Set<String> seated = {};

  /// The cart lines a kitchen chit was built for, by line key.
  final List<String> chitsBuilt = [];

  /// Chits sent to a printer, as (host, bytes).
  final List<(String, List<int>)> chitsSent = [];

  /// Each context's per-line kitchen notes, by line key — mirrors the
  /// core's kv-joined [CartLineView.kitchenNote].
  final Map<String?, Map<String, String>> lineKitchenNotes = {};

  /// Each context's cart-level kitchen note.
  final Map<String?, String> cartKitchenNotes = {};

  /// A printer still working: a print ends when it completes.
  Completer<void>? printing;

  /// How many times the whole cart was printed to the kitchen.
  int cartKitchenChitsBuilt = 0;

  /// Bytes sent for a whole-cart kitchen print, via the till transport.
  final List<List<int>> cartChitsSent = [];

  /// The last sale Charge rang up, as the core was handed it.
  CheckoutInput? checkedOut;

  /// The next sale rings up offline: it lands in the outbox, "Queued".
  bool checkoutQueued = false;

  List<CartLineView> _cartOf(Invocation i) =>
      carts[i.namedArguments[#tableId] as String?] ??= [];

  TillView? get _till => tillOpen
      ? const TillView(
          id: 'sh-1',
          branchId: 'br-1',
          tellerId: 'u-1',
          tellerName: 'Sara',
          openingCashMinor: 85000,
          openedAt: '2026-09-12T15:02:00Z',
          status: 'open',
          isOpen: true,
          verification: 'server',
          openedWhileAnotherOpen: false,
        )
      : null;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // The core's recipe rules, over this fake's own menu; a scene whose
    // menu gives some items steps names them in [recipeItemIds].
    if (invocation.memberName == #cartLineHasRecipe &&
        recipeItemIds.isNotEmpty) {
      final line = invocation.namedArguments[#line]! as CartLineView;
      final ids = line.kind == 'combo'
          ? line.parts.map((p) => p.itemId)
          : [line.itemId];
      if (ids.any(recipeItemIds.contains)) return true;
    }
    final recipe = fakeRecipeInvocation(
      invocation,
      withCombo ? [..._items, _comboItem] : _items,
    );
    if (recipe != null) return recipe;
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final picker = fakeTellerPickInvocation(invocation, pick);
    if (picker != null) return picker;
    final name = invocation.memberName;
    // The order flow, as the core answers it: off, or the scene's units.
    if (name == #orderFlowSettings) {
      return FlowSettings(
        enabled: flowOn,
        receiptQr: false,
        lateAfterMinutes: 10,
        undoToastSeconds: 6,
      );
    }
    if (name == #orderFlowUnits) {
      return flowOn ? flowUnits : const <FlowUnitView>[];
    }
    if (name == #orderFlowOpenOfTicket) return const <FlowUnitView>[];
    if (name == #orderFlowReceiptQr) return null;
    if (name == #orderFlowHandOver ||
        name == #orderFlowReopen ||
        name == #orderFlowCloseAll) {
      return Future<void>.value();
    }
    // Charge, drawn in Fast mode's panel: the core's tender figures restated
    // (checkout's own tests pin the real ones), cash only.
    if (name == #tenderSummary) {
      final a = invocation.namedArguments;
      final due = a[#dueMinor] as int;
      final tendered = a[#tenderedMinor] as int;
      return TenderSummaryView(
        chargeTotalMinor: due,
        dueCashMinor: due,
        changeMinor: tendered > due ? tendered - due : 0,
        shortMinor: due > tendered ? due - tendered : 0,
        splitAllocatedMinor: 0,
        splitRemainingMinor: due,
        dueLabelKey: 'order.total',
        dueIsSubtotal: false,
        showsChange: true,
      );
    }
    if (name == #cashQuickTenders) return const <CashQuickTenderView>[];
    // The sale itself: the core rings the cart up and empties it.
    if (name == #checkout) {
      checkedOut = invocation.namedArguments[#input] as CheckoutInput;
      _cartOf(invocation).clear();
      return Future<ReceiptView>.value(_saleReceipt(queued: checkoutQueued));
    }
    if (name == #availablePaymentMethods) {
      return Future<List<PaymentMethodView>>.value(const [
        PaymentMethodView(
          id: 'cash',
          name: 'Cash',
          isCash: true,
          icon: 'cash',
          color: '#178A4C',
        ),
      ]);
    }
    if (name == #listDiscounts) {
      return Future<List<DiscountView>>.value(const []);
    }
    if (name == #cartRewardLines || name == #ticketRewardLines) {
      return const <RewardLineInput>[];
    }
    if (name == #rewardRedemptions) return const <CheckoutRedemption>[];
    if (name == #canWaiveServiceCharge) return false;
    if (name == #loyaltyAwardWindowOpen) return false;
    if (name == #loyaltySettings) {
      return Future<LoyaltyProgrammeView>.value(
        const LoyaltyProgrammeView(
          enabled: false,
          mode: 'points',
          programName: '',
          balanceLabel: 'points',
        ),
      );
    }
    if (name == #cartDiscount) {
      return Future<CartDiscountView>.value(discount);
    }
    if (name == #cartDiscountId) return Future<String?>.value();
    if (name == #orgLogoLocalPath) return null;
    if (name == #receiptFooter) return '';
    if (name == #tr) {
      final key = invocation.namedArguments[#key] as String? ?? '';
      // The core's REAL tables first (read out of i18n.rs), so the PNGs show
      // the words that ship; the fixtures only cover a key the core lacks.
      // A missing key comes back as the key, exactly as the core does.
      final real = coreWord(key, arabic: rtl);
      if (real != key) return real;
      return (rtl ? _ar[key] : null) ?? _en[key] ?? key;
    }
    if (name == #cartNote) return Future<String?>.value(orderNote);
    if (name == #cartSetNote) {
      orderNote = invocation.namedArguments[#note] as String?;
      return Future<void>.value();
    }
    if (name == #isRtl) return rtl;
    if (name == #locale) return rtl ? 'ar' : 'en';
    if (name == #setLocale) {
      rtl = invocation.namedArguments[#locale] == 'ar';
      return null;
    }
    if (name == #currentSession) {
      return SessionSnapshot(
        userId: 'u-1',
        displayName: 'Sara',
        role: role,
        currencyCode: 'EGP',
        taxRate: 0.14,
        taxInclusive: false,
        serviceChargeRate: 0.12,
        serviceChargeTaxable: false,
        requireTableForOrders: false,
        online: true,
        permissionsLoaded: true,
      );
    }
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) {
      final t = _till;
      return (t?.isOpen ?? false) ? t : null;
    }
    if (name == #currentTill || name == #refreshTill) {
      return Future<TillView?>.value(_till);
    }
    final categoryRow = fakeCategoryRowInvocation(
      invocation,
      () => categories,
      combined,
    );
    if (categoryRow != null) return categoryRow;
    if (name == #listCategories) {
      return Future<List<CategoryView>>.value(categories);
    }
    if (name == #categoryArt) {
      return art[invocation.namedArguments[#key]];
    }
    if (name == #listMenuItems) {
      menuReads++;
      return Future<List<MenuItemView>>.value(
        withCombo ? [..._items, _comboItem] : _items,
      );
    }
    if (name == #comboDetail) return withCombo ? _comboDetail : null;
    if (name == #comboOneTapDraft) {
      oneTapAsked.add(invocation.namedArguments[#itemId] as String);
      return withCombo && comboOneTap
          ? ComboDraft(comboId: 'lunch', qty: 1, picks: [_comboPick()])
          : null;
    }
    if (name == #comboNewDraft) {
      return ComboDraft(comboId: 'lunch', qty: 1, picks: [_comboPick()]);
    }
    if (name == #cartComboDraft) {
      return Future<ComboDraft>.value(
        ComboDraft(
          comboId: 'lunch',
          lineKey: invocation.namedArguments[#lineKey] as String,
          qty: 1,
          picks: [_comboPick()],
        ),
      );
    }
    if (name == #comboQuote) {
      final qty = invocation.namedArguments[#qty] as int;
      return Future<ComboQuoteView>.value(
        ComboQuoteView(
          priceMinor: 8000,
          unitTotalMinor: 8000,
          lineTotalMinor: 8000 * qty,
          surchargeMinor: 0,
          extrasMinor: 0,
          listMinor: 9000 * qty,
          savingMinor: 1000 * qty,
          complete: true,
          pickNeeds: const [],
        ),
      );
    }
    if (name == #cartAddCombo || name == #cartReplaceCombo) {
      final cart = _cartOf(invocation);
      final replace = invocation.namedArguments[#lineKey] as String?;
      final line = _comboCartLine(replace ?? 'combo:lunch-${_comboSeq++}');
      final i = cart.indexWhere((l) => l.key == replace);
      if (i < 0) {
        cart.add(line);
      } else {
        cart[i] = line;
      }
      return Future<List<CartLineView>>.value(List.of(cart));
    }
    if (name == #mealOffer || name == #mealOfferFor) {
      return withCombo
          ? const MealOffer(
              comboId: 'lunch',
              slotId: 's-main',
              name: 'Lunch deal',
              deltaMinor: 5000,
              savingMinor: 0,
              slotHint: '',
            )
          : null;
    }
    if (name == #itemMealDraft || name == #cartMakeItAMeal) {
      mealDrafts.add(name == #itemMealDraft ? 'item' : 'line');
      return Future<ComboDraft>.value(
        ComboDraft(
          comboId: 'lunch',
          lineKey: name == #cartMakeItAMeal
              ? invocation.namedArguments[#lineKey] as String
              : null,
          qty: 1,
          picks: [_comboPick()],
        ),
      );
    }
    if (name == #previewStaffDrink) {
      if (!staffOffered) return null;
      return const StaffDrinkPreviewView(
        offered: true,
        access: ActDecisionView(outcome: 'allow', reason: ''),
        decision: StaffDrinkDecision(
          allowed: false,
          refusal: StaffDrinkRefusal.noteRequired,
          overspent: false,
          pool: StaffPoolDay(
            businessDate: '2026-09-26',
            allowance: 5,
            used: 0,
            remaining: 5,
            over: 0,
          ),
        ),
        reason: '',
        overWarning: '',
        poolLabel: '',
      );
    }
    if (name == #canRecordStaffDrink) return staffOffered;
    // Retargeting the cart parks whatever is in it first and may clear it —
    // both are bridge calls the fake has to answer or the whole flow throws.
    // Recorded, because the ORDER of them is the fix: park, clear, adopt.
    if (name == #holdCartOnTable) {
      parked.add(invocation.namedArguments[#ontoTableId] as String?);
      _cartOf(invocation).clear();
      return Future<bool>.value(false);
    }
    if (name == #assignDraftTable) {
      assigned.add(invocation.namedArguments[#tableId] as String?);
      return Future<void>.value();
    }
    if (name == #discardDraft) {
      discarded.add(invocation.namedArguments[#id] as String);
      return Future<void>.value();
    }
    if (name == #cartClear) {
      cleared += 1;
      _cartOf(invocation).clear();
      return Future<void>.value();
    }
    if (name == #cartMeta) {
      return Future<CartMeta>.value(
        metas[invocation.namedArguments[#tableId] as String?] ??
            const CartMeta(name: ''),
      );
    }
    if (name == #cartSetMeta) {
      metas[invocation.namedArguments[#tableId] as String?] =
          invocation.namedArguments[#meta]! as CartMeta;
      return Future<void>.value();
    }
    // No printer configured: a fired round prints nothing.
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    if (name == #cartAdd) {
      final id = invocation.namedArguments[#itemId] as String;
      final label = invocation.namedArguments[#name] as String;
      final minor = invocation.namedArguments[#unitPriceMinor] as int;
      final i = _cartOf(invocation).indexWhere((l) => l.itemId == id);
      if (i < 0) {
        _cartOf(invocation).add(_cartLine(id, label, minor, 1));
      } else {
        final l = _cartOf(invocation)[i];
        _cartOf(invocation)[i] = _cartLine(id, label, minor, l.qty + 1);
      }
      return Future<List<CartLineView>>.value(List.of(_cartOf(invocation)));
    }
    if (name == #validateItemSelections) {
      return Future<List<GroupViolationView>>.value(const []);
    }
    if (name == #cartAddConfigured) {
      final id = invocation.namedArguments[#itemId] as String;
      addedSizes.add(invocation.namedArguments[#sizeLabel] as String?);
      final item = _items.firstWhere((i) => i.id == id);
      _cartOf(invocation).add(_cartLine(id, item.name, item.basePriceMinor, 1));
      return Future<List<CartLineView>>.value(List.of(_cartOf(invocation)));
    }
    if (name == #fireTicket) {
      _cartOf(invocation).clear();
      return Future<TicketFiredView>.value(
        const TicketFiredView(
          ticketId: 'tk-new',
          queuedOffline: false,
          refused: false,
        ),
      );
    }
    // One cart line's chit: the core routes it to the Grill's printer, so a
    // print lands in `sendToPrinter` where the test can count it.
    if (name == #cartLineChit) {
      final key = invocation.namedArguments[#lineKey] as String;
      chitsBuilt.add(key);
      return Future<CartLineChit>.value(
        CartLineChit(
          chit: KitchenSlip(
            at: '13:05',
            topNotes: const [],
            items: [
              KitchenSlipItem(
                item: key,
                qty: 1,
                modifiers: const [],
                recipe: const [],
                steps: const [],
              ),
            ],
          ),
          preview: [
            const ChitLineView(
              text: 'KITCHEN',
              centered: true,
              bold: true,
              large: false,
            ),
            ChitLineView(
              text: '1x $key',
              centered: false,
              bold: true,
              large: true,
            ),
          ],
          bytes: Uint8List.fromList(const [0x1b, 0x40]),
          target: const ChitPrinterTarget(
            stationName: 'Grill',
            host: '10.0.0.5',
            port: 9100,
          ),
        ),
      );
    }
    if (name == #sendToPrinter) {
      chitsSent.add((
        invocation.namedArguments[#host] as String,
        invocation.namedArguments[#bytes] as List<int>,
      ));
      return printing?.future ?? Future<void>.value();
    }
    if (name == #kitchenSendCart) {
      return Future<bool>(() async {
        await printing?.future;
        return false;
      });
    }
    if (name == #cartLines) {
      final tableId = invocation.namedArguments[#tableId] as String?;
      final notes = lineKitchenNotes[tableId] ?? const {};
      CartLineView withNote(CartLineView l) {
        final note = notes[l.key];
        if (note == null) return l;
        return CartLineView(
          dealCutMinor: 0,
          kind: 'item',
          parts: const [],
          key: l.key,
          itemId: l.itemId,
          name: l.name,
          sizeLabel: l.sizeLabel,
          addons: l.addons,
          optionals: l.optionals,
          notes: l.notes,
          unitPriceMinor: l.unitPriceMinor,
          qty: l.qty,
          lineTotalMinor: l.lineTotalMinor,
          kitchenNote: note,
        );
      }

      return Future<List<CartLineView>>.value([
        for (final l in _cartOf(invocation)) withNote(l),
      ]);
    }
    if (name == #cartSetLineDineIn || name == #cartClearLineModes) {
      // The line keeps its key here (the core re-keys it; no scene reads it).
      final tableId = invocation.namedArguments[#tableId] as String?;
      final lineKey = invocation.namedArguments[#lineKey] as String?;
      final dineIn = invocation.namedArguments[#dineIn] as bool?;
      final lines = carts[tableId] ??= [];
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i];
        if (lineKey != null && l.key != lineKey) continue;
        lines[i] = CartLineView(
          key: l.key,
          itemId: l.itemId,
          name: l.name,
          sizeLabel: l.sizeLabel,
          addons: l.addons,
          optionals: l.optionals,
          notes: l.notes,
          unitPriceMinor: l.unitPriceMinor,
          qty: l.qty,
          lineTotalMinor: l.lineTotalMinor,
          kitchenNote: l.kitchenNote,
          staffDrink: l.staffDrink,
          kind: l.kind,
          parts: l.parts,
          dealCutMinor: l.dealCutMinor,
          dealName: l.dealName,
          dineIn: dineIn,
        );
      }
      return Future<List<CartLineView>>.value(List.of(lines));
    }
    if (name == #cartSetLineKitchenNote) {
      final tableId = invocation.namedArguments[#tableId] as String?;
      final lineKey = invocation.namedArguments[#lineKey] as String;
      final note = invocation.namedArguments[#note] as String?;
      final map = lineKitchenNotes[tableId] ??= {};
      if (note == null) {
        map.remove(lineKey);
      } else {
        map[lineKey] = note;
      }
      return Future<void>.value();
    }
    if (name == #cartClearLineKitchenNote) {
      final tableId = invocation.namedArguments[#tableId] as String?;
      final lineKey = invocation.namedArguments[#lineKey] as String;
      lineKitchenNotes[tableId]?.remove(lineKey);
      return Future<void>.value();
    }
    if (name == #cartSetKitchenNote) {
      final tableId = invocation.namedArguments[#tableId] as String?;
      final note = invocation.namedArguments[#note] as String?;
      if (note == null) {
        cartKitchenNotes.remove(tableId);
      } else {
        cartKitchenNotes[tableId] = note;
      }
      return Future<void>.value();
    }
    if (name == #cartKitchenNote) {
      return Future<String?>.value(
        cartKitchenNotes[invocation.namedArguments[#tableId] as String?],
      );
    }
    if (name == #cartClearKitchenNote) {
      cartKitchenNotes.remove(invocation.namedArguments[#tableId] as String?);
      return Future<void>.value();
    }
    if (name == #cartClearAllKitchenNotes) {
      final tableId = invocation.namedArguments[#tableId] as String?;
      cartKitchenNotes.remove(tableId);
      lineKitchenNotes[tableId]?.clear();
      return Future<void>.value();
    }
    // The whole cart as one kitchen chit — always the till printer, so the
    // test only checks it was asked to build one (never routed by station).
    if (name == #cartKitchenChit) {
      cartKitchenChitsBuilt += 1;
      final lines = _cartOf(invocation);
      final tableId = invocation.namedArguments[#tableId] as String?;
      final cartNote = cartKitchenNotes[tableId];
      return Future<CartKitchenChit>.value(
        CartKitchenChit(
          slip: KitchenSlip(
            at: '13:05',
            topNotes: cartNote == null ? const [] : [cartNote],
            items: [
              for (final l in lines)
                KitchenSlipItem(
                  item: l.name,
                  qty: l.qty,
                  modifiers: const [],
                  recipe: const [],
                  steps: const [],
                ),
            ],
          ),
          cartNote: cartNote,
          bytes: Uint8List.fromList(const [0x1b, 0x40]),
          preview: [
            for (final l in lines)
              ChitLineView(
                text: '${l.qty}x ${l.name}',
                centered: false,
                bold: true,
                large: true,
              ),
          ],
        ),
      );
    }
    if (name == #cartTotals) return Future<CartTotals>.value(totals);
    if (name == #decideDraftAct) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    if (name == #listDrafts) return Future<List<DraftView>>.value(drafts);
    if (name == #switchToDraft) {
      // What the one core call does: park the cart in hand if asked, then
      // bring the draft in.
      final from = invocation.namedArguments[#fromTableId] as String?;
      final inHand = carts[from] ??= [];
      if (invocation.namedArguments[#parkInHand] != null && inHand.isNotEmpty) {
        parked.add(from);
        inHand.clear();
      }
      final id = invocation.namedArguments[#id] as String;
      final draft = drafts.where((d) => d.id == id).firstOrNull;
      // Into the DRAFT's own context — never over another cart.
      final target = (carts[draft?.tableId] ??= [])
        ..clear()
        ..add(_cartLine('latte', 'Latte', 4500, 1));
      return Future<DraftSwitchView>.value(
        DraftSwitchView(
          lines: List.of(target),
          tableId: draft?.tableId,
          tableLabel: draft?.tableLabel,
          name: draft?.name ?? '',
          createdAt: draft?.createdAt ?? '',
          tableTaken: false,
          notices: const [],
        ),
      );
    }
    if (name == #previewConfiguredLine) {
      final id = invocation.namedArguments[#itemId] as String;
      final qty = invocation.namedArguments[#qty] as int;
      final item = _items.firstWhere((i) => i.id == id);
      return Future<LinePreviewView>.value(
        LinePreviewView(
          unitTotalMinor: item.basePriceMinor,
          extrasMinor: 0,
          lineTotalMinor: item.basePriceMinor * qty,
          qty: qty,
          baseMinor: item.basePriceMinor,
          sizeDeltaMinor: 0,
          paid: const [],
          summary: const [],
        ),
      );
    }
    if (name == #cartBillSoFarMinor) {
      final ticket = invocation.namedArguments[#ticketSubtotalMinor] as int;
      return Future<int>.value(ticket + _totals.subtotalMinor);
    }
    if (name == #restoreDraft) {
      _cartOf(invocation)
        ..clear()
        ..add(_cartLine('latte', 'Latte', 4500, 1));
      return Future<List<CartLineView>>.value(List.of(_cartOf(invocation)));
    }
    if (name == #seatTable) {
      seated.add(invocation.namedArguments[#tableId]! as String);
      return Future<void>.value();
    }
    if (name == #floorLayout) {
      if (seated.isEmpty) return Future<FloorLayoutView>.value(_layout);
      return Future<FloorLayoutView>.value(
        FloorLayoutView(
          sections: _layout.sections,
          tables: [
            for (final t in _layout.tables)
              if (seated.contains(t.id))
                _table(
                  id: t.id,
                  label: t.label,
                  x: t.posX,
                  y: t.posY,
                  status: 'seated',
                  seats: t.seats,
                  shape: t.shape,
                )
              else
                t,
          ],
        ),
      );
    }
    if (name == #listOpenTickets) {
      return Future<List<TicketView>>.value(_tickets);
    }
    if (name == #listTransferQueue) {
      return Future<List<TransferQueueView>>.value(const []);
    }
    if (name == #listArrivals) return Future<List<BookingView>>.value(const []);
    if (name == #refreshFloor || name == #refreshCatalog) {
      return Future<void>.value();
    }
    if (name == #refreshConnectivity) return Future<bool>.value(true);
    if (name == #syncStatus) {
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
    if (name == #listTillOrders) {
      return Future<List<OrderSummaryView>>.value(const []);
    }
    if (name == #tillStats || name == #tillStatsChecked) {
      return Future<TillStatsView>.value(
        const TillStatsView(salesMinor: 623000, orderCount: 42),
      );
    }
    if (name == #listItemModifierGroups) {
      return Future<List<ModifierGroupView>>.value(const []);
    }
    if (name == #listItemAddons) {
      return Future<List<ItemAddonView>>.value(const []);
    }
    if (name == #categoryStyle) {
      final cat = invocation.namedArguments[#name] as String? ?? '';
      final accent = switch (cat) {
        'Cold' => '#2F80ED',
        'Food' => '#D98E04',
        _ => '#8B5A2B',
      };
      return CatStyleView(
        icon: 'cafe',
        bgTop: accent,
        bgBottom: accent,
        iconColor: accent,
        accent: accent,
      );
    }
    if (name == #formatTime) {
      final iso = invocation.namedArguments[#rfc3339] as String? ?? '';
      final t = DateTime.tryParse(iso)?.toLocal();
      if (t == null) return '19:17';
      String two(int v) => v.toString().padLeft(2, '0');
      return '${two(t.hour)}:${two(t.minute)}';
    }
    if (name == #clockSkewMinutes) return 0;
    if (name == #appRoute) return AppRoute.order;
    if (name == #isRealtimeSubscribed) return false;
    return null;
  }
}

// ── a combo, for the legacy panel's combo flows ─────────────────────────────

const _comboItem = MenuItemView(
  kind: 'combo',
  id: 'lunch',
  name: 'Lunch deal',
  categoryId: 'food',
  basePriceMinor: 8000,
  isActive: true,
  allowedAddonIds: [],
  sizes: [],
  addonSlots: [],
  optionalFields: [],
  recipes: [],
  recipeSteps: [],
);

ComboPickInput _comboPick() => const ComboPickInput(
  slotId: 's-main',
  itemId: 'croissant',
  qty: 1,
  addons: [],
  doses: [],
  optionalFieldIds: [],
);

const _comboDetail = ComboDetail(
  id: 'lunch',
  name: 'Lunch deal',
  priceMinor: 8000,
  isFixed: false,
  availableNow: true,
  slots: [
    ComboSlotDetail(
      id: 's-main',
      name: 'Main',
      min: 1,
      max: 1,
      ruleLabel: 'Choose 1',
      defaultItemId: 'croissant',
      choices: [
        ComboChoiceDetail(
          itemId: 'croissant',
          name: 'Croissant',
          basePriceMinor: 3000,
          surchargeMinor: 0,
          sizes: [],
          isDefault: true,
          customisable: false,
          mustCustomise: false,
          available: true,
        ),
        ComboChoiceDetail(
          itemId: 'cake',
          name: 'Chocolate cake',
          basePriceMinor: 6000,
          surchargeMinor: 0,
          sizes: [],
          isDefault: false,
          customisable: false,
          mustCustomise: false,
          available: true,
        ),
      ],
    ),
  ],
);

CartLineView _comboCartLine(String key) => CartLineView(
  key: key,
  itemId: 'lunch',
  name: 'Lunch deal',
  kind: 'combo',
  unitPriceMinor: 8000,
  qty: 1,
  lineTotalMinor: 8000,
  addons: const [],
  optionals: const [],
  dealCutMinor: 0,
  parts: const [
    CartPartView(
      slotId: 's-main',
      slotName: 'Main',
      itemId: 'croissant',
      itemName: 'Croissant',
      qty: 1,
      unitPriceMinor: 3000,
      shareMinor: 8000,
      surchargeMinor: 0,
      addons: [],
      optionals: [],
    ),
  ],
);

// ── harness ────────────────────────────────────────────────────────────────

Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  const dir = '../../design_system/assets/fonts';
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('$dir/$family-$cut.ttf');
      if (!file.existsSync()) return;
      loader.addFont(file.readAsBytes().then(ByteData.sublistView));
    }
    await loader.load();
  }
}

Future<ProviderContainer> _mount(
  WidgetTester tester, {
  required Widget screen,
  required Size size,
  _FakeBridge? bridge,
  bool dark = false,
  SellLayout layout = SellLayout.standard,
  bool shell = false,
  double textScale = 1,
  FakeViewPadding? safeArea,
  TillConnection? connection,
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  if (safeArea != null) {
    // A notch and a home indicator: the same numbers as both the padding
    // and the view padding, as a device with no keyboard up reports them.
    tester.view.padding = safeArea;
    tester.view.viewPadding = safeArea;
  }
  if (textScale != 1) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
  }
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final fake = bridge ?? _FakeBridge();
  final container = ProviderContainer(
    overrides: [
      bridgeProvider.overrideWithValue(fake),
      sellLayoutProvider.overrideWith(
        () => SellLayoutNotifier(initial: layout),
      ),
      if (connection != null) tillConnectionOverride(connection),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: dark ? MadarTheme.dark() : MadarTheme.light(),
          locale: Locale(fake.rtl ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          // In the shell: the app's own Done bar over the keyboard, where the
          // app draws it (above the navigator).
          builder: shell
              ? (context, child) => MadarKeyboardDoneBar(
                  child: Directionality(
                    textDirection: fake.rtl
                        ? TextDirection.rtl
                        : TextDirection.ltr,
                    child: child ?? const SizedBox.shrink(),
                  ),
                )
              : null,
          home: Directionality(
            textDirection: fake.rtl ? TextDirection.rtl : TextDirection.ltr,
            child: shell ? _ShellFrame(rtl: fake.rtl, child: screen) : screen,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 400));
  return container;
}

/// Items a scene's own menu gives a recipe card (steps): the core's
/// `cartLineHasRecipe` answers true for a line of one.
Set<String> recipeItemIds = const {};

/// The chrome the Sell tab really sits in (the app's `RoleShell`): the rail
/// and the top bar on a tablet, the top bar and the tab bar on a phone. The
/// body is the tab's own page stack with the insets the chrome already paid
/// taken off, exactly as the shell hands it over. Without it a screen is
/// measured 88 points wider and 56 taller than any teller ever sees it.
class _ShellFrame extends StatefulWidget {
  const _ShellFrame({required this.rtl, required this.child});

  final bool rtl;
  final Widget child;

  @override
  State<_ShellFrame> createState() => _ShellFrameState();
}

class _ShellFrameState extends State<_ShellFrame> {
  final _stack = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final layout = MadarLayout.of(context);
    String w(String key) => coreWord(key, arabic: widget.rtl);
    return Material(
      color: context.madarColors.chrome,
      child: MadarShellScaffold(
        // The teller's tabs where a floor is authored.
        tabs: [
          MadarTab(key: 'sell', label: w('nav.sell'), glyph: MadarGlyph.bag),
          MadarTab(key: 'floor', label: w('nav.floor'), glyph: MadarGlyph.grid),
          MadarTab(
            key: 'queue',
            label: w('nav.queue'),
            glyph: MadarGlyph.inbox,
            badge: 2,
          ),
          MadarTab(
            key: 'orders',
            label: w('nav.orders'),
            glyph: MadarGlyph.list,
          ),
          MadarTab(key: 'till', label: w('nav.till'), glyph: MadarGlyph.wallet),
        ],
        selectedIndex: 0,
        onSelect: (_) {},
        person: const MadarPerson(name: 'Sara', initial: 'S'),
        topBar: MadarTopBar(
          title: widget.rtl ? 'فرع وسط البلد' : 'Downtown',
          subtitle: 'TILL-01',
          pill: MadarOutboxPill(
            state: OutboxState.synced,
            label: w('chrome.online'),
          ),
        ),
        body: MediaQuery.removePadding(
          context: context,
          removeTop: true,
          removeBottom: layout.isPhone,
          child: MadarTabStack(
            navigatorKey: _stack,
            active: true,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  final error = tester.takeException();
  // Rendering: the picture is written BEFORE the layout check, so a frame
  // that overflowed can be looked at (the stripe says where).
  if (_render) await _writeFrame(tester, name);
  expect(error, isNull, reason: '$name laid out cleanly');
}

Future<void> _writeFrame(
  WidgetTester tester,
  String name, {
  double pixelRatio = 2,
  String dir = 'build/render',
}) async {
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  // Real async under the test binding's fake clock: the screens keep
  // periodic timers (a minute clock, the gated poll), and awaiting an engine
  // future outside `runAsync` leaves the fake clock spinning them forever.
  final bytes = await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    return await image.toByteData(format: ui.ImageByteFormat.png);
  });
  final out = Directory(dir)..createSync(recursive: true);
  File('${out.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
}

// ── make it a meal (T2 B3) ─────────────────────────────────────────────────

/// The Latte's meal: a one-slot combo holding the Latte, with the Latte's
/// "Make it a meal" on its item sheet. Every figure is the fixture's.
class _MealBridge extends _FakeBridge {
  _MealBridge();

  /// Every configured add the core was asked for, by item id.
  final List<String> configuredAdds = [];

  /// Every combo the core put on a cart.
  int combosAdded = 0;

  /// The next configured add fails with something that is not a refusal —
  /// the kind of failure that used to die in an unawaited future.
  Object? breakAdd;

  /// Held open: the Latte's options have not answered yet.
  Completer<List<ModifierGroupView>>? slowGroups;

  /// The combo has gone from this till's menu.
  bool comboGone = false;

  static const _slot = ComboSlotDetail(
    id: 's-coffee',
    name: 'Coffee',
    min: 1,
    max: 1,
    ruleLabel: 'Pick 1',
    defaultItemId: 'latte',
    choices: [
      ComboChoiceDetail(
        itemId: 'latte',
        name: 'Latte',
        basePriceMinor: 4500,
        surchargeMinor: 0,
        sizes: [],
        isDefault: true,
        customisable: false,
        mustCustomise: false,
        available: true,
      ),
    ],
  );

  static final _picks = [
    const ComboPickInput(
      slotId: 's-coffee',
      itemId: 'latte',
      qty: 1,
      addons: [],
      doses: [],
      optionalFieldIds: [],
    ),
  ];

  /// How long a bridge answer takes (a device's thread pool, not a
  /// microtask): the long press's sheet then opens after the finger lifts.
  Duration latency = Duration.zero;

  Future<T> _later<T>(T value) => Future<T>.delayed(latency, () => value);

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    final a = invocation.namedArguments;
    if (name == #mealOffer || name == #mealOfferFor) {
      return a[#itemId] == 'latte'
          ? const MealOffer(
              comboId: 'meal',
              slotId: 's-coffee',
              name: 'Coffee & Treat',
              deltaMinor: 2000,
              savingMinor: 0,
              slotHint: '',
            )
          : null;
    }
    if (name == #itemMealDraft) {
      return Future<ComboDraft>.value(
        ComboDraft(comboId: 'meal', qty: 1, picks: _picks),
      );
    }
    if (name == #comboDetail) {
      if (comboGone) return null;
      return const ComboDetail(
        id: 'meal',
        name: 'Coffee & Treat',
        priceMinor: 6500,
        isFixed: false,
        availableNow: true,
        slots: [_slot],
      );
    }
    if (name == #comboNewDraft) {
      return ComboDraft(comboId: 'meal', qty: 1, picks: _picks);
    }
    if (name == #comboQuote) {
      return Future<ComboQuoteView>.value(
        const ComboQuoteView(
          priceMinor: 6500,
          unitTotalMinor: 6500,
          lineTotalMinor: 6500,
          surchargeMinor: 0,
          extrasMinor: 0,
          listMinor: 6500,
          savingMinor: 0,
          complete: true,
          pickNeeds: [],
        ),
      );
    }
    if (name == #cartAddCombo) {
      combosAdded += 1;
      _cartOf(invocation).add(
        const CartLineView(
          dealCutMinor: 0,
          kind: 'combo',
          parts: [],
          key: 'combo:meal|s-coffee:latte',
          itemId: 'meal',
          name: 'Coffee & Treat',
          addons: [],
          optionals: [],
          unitPriceMinor: 6500,
          qty: 1,
          lineTotalMinor: 6500,
        ),
      );
      return Future<List<CartLineView>>.value(List.of(_cartOf(invocation)));
    }
    if (name == #cartAddConfigured) {
      final broken = breakAdd;
      if (broken != null) {
        breakAdd = null;
        return Future<List<CartLineView>>.error(broken);
      }
      configuredAdds.add(a[#itemId] as String);
    }
    // The Latte as T2's menu has it: its recipe names full-fat milk, so a
    // tap is a configured add (the milk rides the line).
    if (name == #listMenuItems) {
      menuReads++;
      return Future<List<MenuItemView>>.value([
        for (final i in _items)
          if (i.id == 'latte')
            const MenuItemView(
              kind: 'item',
              id: 'latte',
              name: 'Latte',
              categoryId: 'hot',
              basePriceMinor: 4500,
              isActive: true,
              allowedAddonIds: [],
              sizes: [],
              addonSlots: [],
              optionalFields: [],
              recipes: [],
              recipeSteps: [],
              defaultMilkAddonId: 'full',
            )
          else
            i,
        // The meal itself, sold on its own too.
        const MenuItemView(
          kind: 'combo',
          id: 'meal',
          name: 'Coffee & Treat',
          categoryId: 'hot',
          basePriceMinor: 6500,
          isActive: true,
          allowedAddonIds: [],
          sizes: [],
          addonSlots: [],
          optionalFields: [],
          recipes: [],
          recipeSteps: [],
        ),
      ]);
    }
    if (name == #listItemAddons && a[#itemId] == 'latte') {
      return _later<List<ItemAddonView>>(const [
        ItemAddonView(
          addonItemId: 'full',
          name: 'Full fat',
          addonType: 'milk_type',
          chargedPriceMinor: 0,
        ),
        ItemAddonView(
          addonItemId: 'oat',
          name: 'Oat milk',
          addonType: 'milk_type',
          chargedPriceMinor: 4000,
        ),
      ]);
    }
    if (name == #listItemModifierGroups &&
        a[#itemId] == 'latte' &&
        slowGroups != null) {
      return slowGroups!.future;
    }
    if (name == #listItemModifierGroups && a[#itemId] == 'latte') {
      return _later<List<ModifierGroupView>>(const [
        ModifierGroupView(
          groupId: 'g-milk',
          name: 'milk_type',
          kind: ModifierGroupKind.addon,
          addonType: 'milk_type',
          isRequired: false,
          minSelections: 0,
          maxSelections: 1,
          defaultOptionId: 'full',
          options: [
            ModifierOptionView(
              id: 'full',
              name: 'Full fat',
              chargedPriceMinor: 0,
            ),
            ModifierOptionView(
              id: 'oat',
              name: 'Oat milk',
              chargedPriceMinor: 4000,
            ),
          ],
        ),
      ]);
    }
    return super.noSuchMethod(invocation);
  }
}

// ── the keyboard over the Sell screen (T2 B1) ──────────────────────────────

/// The cart T2 had when the keyboard came up: a combo with its parts and a
/// plain Latte the staff pool offers — tall enough that its fixed rows alone
/// outgrew the ~300 px an iPad in landscape keeps above the keyboard.
class _StaffBridge extends _FakeBridge {
  _StaffBridge({super.rtl});

  static const _combo = CartLineView(
    dealCutMinor: 0,
    kind: 'combo',
    key: 'combo:meal',
    itemId: 'meal',
    name: 'Coffee & Treat',
    addons: [],
    optionals: [],
    unitPriceMinor: 25000,
    qty: 1,
    lineTotalMinor: 25000,
    parts: [
      CartPartView(
        slotId: 's-coffee',
        slotName: 'Coffee',
        itemId: 'latte',
        itemName: 'Latte',
        qty: 1,
        unitPriceMinor: 12500,
        shareMinor: 7440,
        surchargeMinor: 0,
        addons: [
          CartAddonView(
            addonItemId: 'full',
            name: 'Full fat milk',
            qty: 1,
            priceModifierMinor: 0,
          ),
        ],
        optionals: [],
      ),
      CartPartView(
        slotId: 's-dessert',
        slotName: 'Dessert',
        itemId: 'vanilla',
        itemName: 'Vanilla Soft Serve',
        sizeLabel: 'small',
        qty: 1,
        unitPriceMinor: 11500,
        shareMinor: 6846,
        surchargeMinor: 0,
        addons: [],
        optionals: [],
      ),
      CartPartView(
        slotId: 's-bite',
        slotName: 'Bite',
        itemId: 'brownies',
        itemName: 'Brownies',
        qty: 1,
        unitPriceMinor: 12000,
        shareMinor: 10714,
        surchargeMinor: 0,
        addons: [],
        optionals: [],
      ),
    ],
  );

  static const _latte = CartLineView(
    dealCutMinor: 0,
    kind: 'item',
    parts: [],
    key: 'k-latte',
    itemId: 'latte',
    name: 'Latte',
    addons: [
      CartAddonView(
        addonItemId: 'full',
        name: 'Full fat milk',
        qty: 1,
        priceModifierMinor: 0,
      ),
    ],
    optionals: [],
    unitPriceMinor: 12500,
    qty: 1,
    lineTotalMinor: 12500,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName;
    if (name == #previewStaffDrink) {
      final input = invocation.namedArguments[#input]! as StaffDrinkInput;
      final hasNote = input.note.trim().isNotEmpty;
      const pool = StaffPoolDay(
        businessDate: '2026-09-26',
        allowance: 10,
        used: 0,
        remaining: 10,
        over: 0,
      );
      return StaffDrinkPreviewView(
        // Offered on a plain line only: never inside a combo.
        offered: input.menuItemId == 'latte',
        access: const ActDecisionView(outcome: 'allow', reason: ''),
        decision: StaffDrinkDecision(
          allowed: hasNote,
          refusal: hasNote ? null : StaffDrinkRefusal.noteRequired,
          overspent: false,
          pool: pool,
        ),
        reason: hasNote ? '' : coreWord('staff_pool.refused.note', arabic: rtl),
        overWarning: '',
        poolLabel: coreWord(
          'staff_pool.left_today',
          arabic: rtl,
        ).replaceAll('{count}', '10'),
      );
    }
    if (name == #takeStaffDrinkNotices) return <String>[];
    return super.noSuchMethod(invocation);
  }
}
