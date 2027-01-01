/// Test support: the core's own words, for widget and render tests.
///
/// A test cannot load the Rust library, so a fake bridge answers `tr`. Fakes
/// used to answer from a hand-copied table, and every key the copy lacked
/// rendered as its raw key in the PNGs ("charge.no_methods" where a person
/// would read a sentence) — the pictures were then no evidence of what a
/// teller sees. This reads the real EN and AR tables straight out of
/// `rust-core/crates/madar-core/src/i18n.rs`, so a render test shows the
/// words that ship, and a word changed in the core changes in the picture.
///
/// Not for app code: it reads a source file off disk.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/src/connection/connection_provider.dart';
import 'package:app_core/src/connection/till_connection.dart';
import 'package:app_core/src/generated/capabilities.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:rust_bridge/rust_bridge.dart';

/// The rooms a sheet that moves money must still say its refusal in: the till's
/// usual window and the smallest it allows, plain and at the largest text, and
/// two tablets with the keyboard up.
const List<
  ({String name, double width, double height, double keyboard, double text})
>
kMoneySheetRooms = [
  (name: 'usual', width: 1280, height: 720, keyboard: 0, text: 1),
  (name: 'usual, large text', width: 1280, height: 720, keyboard: 0, text: 1.6),
  (name: 'smallest', width: 720, height: 460, keyboard: 0, text: 1),
  (
    name: 'smallest, large text',
    width: 720,
    height: 460,
    keyboard: 0,
    text: 1.6,
  ),
  (name: 'tablet, keyboard', width: 1024, height: 768, keyboard: 380, text: 1),
  (
    name: 'small tablet, keyboard',
    width: 960,
    height: 600,
    keyboard: 330,
    text: 1,
  ),
];

final Map<String, Map<String, String>> _tables = {};

/// The core's table for [lang] (`en` or `ar`), parsed once per test process.
Map<String, String> coreWordTable(String lang) =>
    _tables[lang] ??= _parse(_i18nSource(), lang);

/// `bridge.tr` as the core resolves it: the locale's language, then English,
/// then the key itself.
String coreWord(String key, {bool arabic = false}) {
  if (arabic) {
    final ar = coreWordTable('ar')[key];
    if (ar != null) return ar;
  }
  return coreWordTable('en')[key] ?? key;
}

/// `bridge.trCount` as the core resolves it: the form a count [n] takes
/// (`<key>_<form>`, Arabic's six by the core's `plural_of`), else the key.
String coreWordCount(String key, int n, {bool arabic = false}) {
  final c = n.abs();
  final String form;
  if (!arabic) {
    form = c == 1 ? 'one' : 'other';
  } else if (c == 0) {
    form = 'zero';
  } else if (c == 1) {
    form = 'one';
  } else if (c == 2) {
    form = 'two';
  } else if (c % 100 >= 3 && c % 100 <= 10) {
    form = 'few';
  } else if (c % 100 >= 11) {
    form = 'many';
  } else {
    form = 'other';
  }
  final own = coreWordTable(arabic ? 'ar' : 'en')['${key}_$form'];
  return own ?? coreWord(key, arabic: arabic);
}

String _i18nSource() {
  var dir = Directory.current.absolute;
  while (true) {
    final file = File('${dir.path}/rust-core/crates/madar-core/src/i18n.rs');
    if (file.existsSync()) return file.readAsStringSync();
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'coreWordTable: rust-core/crates/madar-core/src/i18n.rs not found '
        'above ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

/// The `"key" => "value"` arms of `fn en` / `fn ar` — including the arms
/// written as a block (`"key" => { "value" }`) when a line runs long.
Map<String, String> _parse(String source, String lang) {
  final start = source.indexOf('fn $lang(key: &str)');
  if (start < 0) throw StateError('coreWordTable: no `fn $lang` in i18n.rs');
  // The table ends where the next top-level item begins.
  final next = source.indexOf('\nfn ', start + 1);
  final tests = source.indexOf('\n#[cfg(test)]', start + 1);
  final ends = [next, tests].where((i) => i > 0);
  final end = ends.isEmpty
      ? source.length
      : ends.reduce((a, b) => a < b ? a : b);
  final body = source.substring(start, end);
  final arm = RegExp(r'"([A-Za-z0-9_.\-]+)"\s*=>\s*\{?\s*"((?:[^"\\]|\\.)*)"');
  return {
    for (final m in arm.allMatches(body))
      m.group(1)!: m
          .group(2)!
          .replaceAll(r'\"', '"')
          .replaceAll(r'\n', '\n')
          .replaceAllMapped(
            RegExp(r'\\u\{([0-9A-Fa-f]+)\}'),
            (u) => String.fromCharCode(int.parse(u.group(1)!, radix: 16)),
          )
          .replaceAll(r'\\', r'\'),
  };
}

// ── capabilities in fake bridges ───────────────────────────────────────────

const _ownerRoles = {'super_admin', 'org_admin'};
const _knownRoles = {'branch_manager', 'teller', 'waiter', 'kitchen'};

/// A stand-in for `MadarBridge.can` in hand-written fake bridges. Fakes
/// describe a person by role; the real core answers from effective
/// capabilities. This maps a role to the registry defaults the screens gate
/// on, so a fake "waiter" behaves like a waiter. A null or unknown role is a
/// teller, which is what the fakes meant before.
bool fakeCan(String? role, String cap) {
  final r = role ?? 'teller';
  if (_ownerRoles.contains(r)) return true;
  final manager = r == 'branch_manager';
  final teller = r == 'teller' || manager || !_knownRoles.contains(r);
  switch (cap) {
    case Cap.paymentsTake || Cap.tillOpen || Cap.ordersCreate:
      return teller;
    case Cap.ticketsOpen:
      return teller || r == 'waiter';
    case Cap.kitchenDisplayRead:
      return true;
    case Cap.tillReadBranch ||
        Cap.tillForceClose ||
        Cap.reportsPosMetrics ||
        Cap.inventoryWasteRecord:
      return manager;
    default:
      return teller || r == 'waiter';
  }
}

/// `noSuchMethod` helper for the till's "needs a manager" list: an empty one,
/// so a fake bridge that has no opinion renders a silent indicator instead of
/// throwing. Returns null when the invocation is something else.
Object? fakeManagerActionsInvocation(Invocation invocation) {
  if (invocation.memberName == #pendingManagerActions) {
    return const ManagerActionsView(
      count: 0,
      items: [],
      headline: '',
      canAuthorize: false,
      blockedReason: '',
    );
  }
  if (invocation.memberName == #refreshReviewFlags) return Future<int>.value(0);
  return null;
}

/// `noSuchMethod` helper: the core's recipe rules over a fake's own [items],
/// or null when the invocation is something else.
///
/// As the core answers for a menu whose options carry no lines: an item has
/// recipe lines when its sizes do; a cart line has a recipe when its item (or
/// any of a combo's items) has lines or steps. A test about a drink whose
/// ingredients come only from its choice answers these itself.
bool? fakeRecipeInvocation(
  Invocation invocation,
  Iterable<MenuItemView> items,
) {
  final name = invocation.memberName;
  final a = invocation.namedArguments;
  if (name == #itemHasRecipeLines || name == #itemHasRecipe) {
    final id = a[#itemId]! as String;
    return items.any(
      (i) =>
          i.id == id &&
          (i.recipes.isNotEmpty ||
              (name == #itemHasRecipe && i.recipeSteps.isNotEmpty)),
    );
  }
  if (name == #cartLineHasRecipe) {
    final line = a[#line]! as CartLineView;
    final ids = line.kind == 'combo'
        ? line.parts.map((p) => p.itemId).toSet()
        : {line.itemId};
    return items.any(
      (i) =>
          ids.contains(i.id) &&
          (i.recipes.isNotEmpty || i.recipeSteps.isNotEmpty),
    );
  }
  return null;
}

/// `noSuchMethod` helper: the answer for a `can` / `canAskManager`
/// invocation, or null when the invocation is something else.
///
/// [role] is read only for a `can` call, so a fake whose `currentSession` is
/// itself answered by `noSuchMethod` does not recurse.
Object? fakeCanInvocation(Invocation invocation, String? Function() role) {
  if (invocation.memberName == #can) {
    return fakeCan(role(), invocation.namedArguments[#cap]! as String);
  }
  if (invocation.memberName == #canAskManager) return false;
  // The core's recipe rules, for a fake with no menu to answer from: nothing
  // has a recipe. A fake that holds items answers first, with
  // [fakeRecipeInvocation].
  if (invocation.memberName == #itemHasRecipeLines ||
      invocation.memberName == #itemHasRecipe ||
      invocation.memberName == #cartLineHasRecipe) {
    return false;
  }
  // The drawer figures (cash spot design): shown unless a test says blind.
  if (invocation.memberName == #tillFiguresVisible) return true;
  // The tablet's offline sign-in list (AUTH-3): served, unless a test says
  // the server wants a manager to key this tablet first.
  if (invocation.memberName == #offlineSignInNeedsManager) return false;
  // The waste screen is offered to whoever holds the capability.
  if (invocation.memberName == #canRecordWaste) {
    return fakeCan(role(), 'inventory.waste.record');
  }
  return fakeNoHubInvocation(invocation);
}

/// `noSuchMethod` helper: a shop with no main device, which is every shop
/// until its owner switches one on. The two local reads the screens make, or
/// null when the invocation is something else.
Object? fakeNoHubInvocation(Invocation invocation) =>
    switch (invocation.memberName) {
      #hubStatus => const HubStatusView(
        isOn: false,
        here: false,
        ready: false,
        problem: '',
      ),
      #hubBills => const <HubBillView>[],
      #hubStillMine => true,
      #hubUnfinished => const <HubUnfinishedView>[],
      #hubPayments => const <HubPaymentView>[],
      // No way of paying to offer, unless a test has a [FakeMoneyBack].
      #moneyWays => const <PaymentMethodView>[],
      #newAct => 'act',
      _ => null,
    };

// ── the till's connection state in fakes ──────────────────────────────────

/// The relay down, nothing found: what a fake with no LAN story answers.
const LanStatusView kLanOff = LanStatusView(
  running: false,
  peerCount: 0,
  manualHubCount: 0,
  beaconActive: false,
  mdnsActive: false,
  nativeDiscoveryActive: false,
  peerSkewMinutes: 0,
);

/// `noSuchMethod` helper: the LOCAL reads the till's connection state makes
/// besides `syncStatus` (the LAN relay down, no live stream, the clock
/// right), or null when the invocation is something else. Call it LAST, just
/// before the fake's fallback, so a fake that tells its own LAN or clock
/// story answers first. A fake whose fallback returns a `Future.error` must
/// answer these: the state reads them synchronously.
Object? fakeConnectionInvocation(Invocation invocation) =>
    switch (invocation.memberName) {
      #lanStatus => kLanOff,
      #lanActive => false,
      #lanPeerCount => 0,
      #isRealtimeSubscribed => false,
      #clockSkewMinutes => 0,
      _ => null,
    };

/// `noSuchMethod` helper: the USB printer bridge calls as a fake with no USB
/// printer answers them (none listed, a send that succeeds, the writes
/// accepted), or null when the invocation is something else. A bridge method
/// a fake does not answer returns null, which breaks the caller.
Object? fakeUsbInvocation(Invocation invocation) =>
    switch (invocation.memberName) {
      #usbPrinters => Future<List<UsbPrinterView>>.value(const []),
      #usbPrinterSend => Future<UsbSendResult>.value(
        const UsbSendResult(ok: true),
      ),
      #setDevicePrinterUsb => Future<void>.value(),
      #setDevicePrinterUsbBaud => Future<void>.value(),
      _ => null,
    };

/// The core's sync view as a fake answers `syncStatus`: online, nothing
/// waiting, data fresh, unless a test says otherwise.
SyncStatusView fakeSyncStatus({
  bool online = true,
  int pending = 0,
  int dead = 0,
  int blocked = 0,
  bool blockedClose = false,
  bool authPaused = false,
  String freshness = 'fresh',
  String? freshnessReason,
  String? freshnessBanner,
  String? staleReason,
  String? lastOkAt,
  List<String> repairedTypes = const [],
  String phase = 'idle',
}) => SyncStatusView(
  phase: phase,
  pendingOutbox: pending,
  deadOutbox: dead,
  lastOkAt: lastOkAt,
  staleReason: staleReason,
  assets: AssetSyncView(
    needed: 0,
    missing: 0,
    downloading: false,
    bytesDone: BigInt.zero,
    bytesTotal: BigInt.zero,
  ),
  online: online,
  authPaused: authPaused,
  blocked: blocked,
  blockedClose: blockedClose,
  freshness: FreshnessView(
    state: freshness,
    reason: freshnessReason,
    banner: freshnessBanner,
  ),
  catalogFreshness: const FreshnessView(state: 'fresh'),
  repairedTypes: repairedTypes,
);

/// A connection state a widget test fixes: [tillConnectionOverride] puts it
/// in place of the live one. It reads no bridge, runs no check and keeps no
/// timer; [set] moves it.
class FixedTillConnection extends TillConnectionNotifier {
  /// Starts at [initial].
  FixedTillConnection(this.initial);

  /// The state the test starts from.
  final TillConnection initial;

  @override
  TillConnection build() => initial;

  /// Move the state (the test plays the core).
  // ignore: use_setters_to_change_properties
  void set(TillConnection next) => state = next;

  @override
  void sample() {}

  @override
  void requestCheck({bool force = false}) {}

  @override
  Future<void> checkNow() async {}

  @override
  void startBeat() {}
}

/// Replace the till's connection state with [connection] for a test.
Override tillConnectionOverride(TillConnection connection) =>
    tillConnectionProvider.overrideWith(() => FixedTillConnection(connection));

/// A signed-in till that reaches the server, nothing waiting.
const TillConnection kOnlineConnection = TillConnection(
  signedIn: true,
  server: ServerReach.online,
);

/// A signed-in till that cannot reach the server.
const TillConnection kOfflineConnection = TillConnection(
  signedIn: true,
  server: ServerReach.offline,
  problem: ConnectionProblem.network,
);

// ── "Who's serving?" in fakes ──────────────────────────────────────────────

/// The picker of a branch that does not ask (`pick_teller_at_checkout` off):
/// no section and no gate — what every fake written before it meant.
const TellerPick kTellerPickOff = TellerPick(
  required_: false,
  requiredOnline: false,
  atHandover: false,
  mode: PickMode.all,
  primary: [],
  more: [],
);

/// `noSuchMethod` helper: [pick] (off unless given) for a `tellerPick`
/// invocation, or null when the invocation is something else.
Object? fakeTellerPickInvocation(
  Invocation invocation, [
  TellerPick pick = kTellerPickOff,
]) => switch (invocation.memberName) {
  #tellerPick => pick,
  // Asked of every bill beside it before Charge opens: not paid yet.
  #billPaidKey => '',
  // Nor is any money taken twice.
  #paidTwice => const <PaidTwiceView>[],
  _ => null,
};

// ── the Sell screen's category row in fakes ────────────────────────────────

/// `noSuchMethod` helper: the Sell screen's category row as the core answers
/// it, or null when the invocation is something else.
///
/// `listCombinedCategories` answers [combined] (none unless given: a shop
/// with no combined category, or a server that predates them), and
/// `categoryRow` answers them first and then every one of the fake's own
/// [categories] that is on, in the order given: the core's rule restated for
/// a fake, which holds no rows to run it over.
Object? fakeCategoryRowInvocation(
  Invocation invocation,
  Iterable<CategoryView> Function() categories, [
  List<CombinedCategoryView> combined = const [],
]) {
  if (invocation.memberName == #listCombinedCategories) {
    return Future<List<CombinedCategoryView>>.value(combined);
  }
  if (invocation.memberName == #categoryRow) {
    return Future<List<CategoryRowEntryView>>.value([
      for (final c in combined)
        CategoryRowEntryView(kind: 'combined', id: c.id),
      for (final c in categories())
        if (c.isActive) CategoryRowEntryView(kind: 'category', id: c.id),
    ]);
  }
  return null;
}

// ── the date-range picker's chrome in fakes ────────────────────────────────

/// The core's `date_picker_chrome` as a fake bridge should answer it: a fixed
/// branch-local today, the owner's SATURDAY week start, and the same month
/// and weekday words `timefmt.rs` / `display.rs` carry.
///
/// [today] is `YYYY-MM-DD`; the default is a Saturday, so a test that asks for
/// "this week" gets a one-day week and the grid's first column is today's.
DatePickerChromeView fakeDatePickerChrome({
  bool arabic = false,
  String today = '2026-09-19',
}) => DatePickerChromeView(
  today: today,
  weekStart: 6,
  weekdays: arabic
      ? const ['سبت', 'حد', 'اتنين', 'تلات', 'أربع', 'خميس', 'جمعة']
      : const ['Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri'],
  months: arabic
      ? const [
          'يناير',
          'فبراير',
          'مارس',
          'أبريل',
          'مايو',
          'يونيو',
          'يوليو',
          'أغسطس',
          'سبتمبر',
          'أكتوبر',
          'نوفمبر',
          'ديسمبر',
        ]
      : const [
          'January',
          'February',
          'March',
          'April',
          'May',
          'June',
          'July',
          'August',
          'September',
          'October',
          'November',
          'December',
        ],
  monthsShort: arabic
      ? const [
          'يناير',
          'فبراير',
          'مارس',
          'أبريل',
          'مايو',
          'يونيو',
          'يوليو',
          'أغسطس',
          'سبتمبر',
          'أكتوبر',
          'نوفمبر',
          'ديسمبر',
        ]
      : const [
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec',
        ],
);

// ── customers from a real history ──────────────────────────────────────────

/// The Customers tab's rows and profiles as the core computed them from a
/// café's real sales (`rust-core/crates/madar-core/src/fixtures/
/// customer_views.json`: MadarRust's profile compute over raw orders, then
/// the till's own analytics; regenerate both, never edit). A render or a
/// screenshot shows only numbers the analytics can produce. Customer ids are
/// the fixture's keys (`c-mona`).
/// A fake core's answer to `cartSetCustomer`: [m] with the customer set, or
/// taken off leaving nothing of them (the order's name goes with them while it
/// is still theirs). The same rule as the core's `cart::with_customer`, so a
/// fake bridge answers what the real one would.
CartMeta fakeCartWithCustomer(CartMeta m, String? id, String? name) {
  final pick = id?.trim();
  if (pick != null && pick.isNotEmpty) {
    final n = name?.trim();
    final named = n != null && n.isNotEmpty;
    return CartMeta(
      orderEpoch: m.orderEpoch,
      name: named ? n : m.name,
      draftId: m.draftId,
      bookingId: m.bookingId,
      tableLabel: m.tableLabel,
      guestName: m.guestName,
      startedAt: m.startedAt,
      covers: m.covers,
      customerId: pick,
      customerName: named ? n : null,
      dineIn: m.dineIn,
    );
  }
  final theirs = m.customerName?.trim();
  final drop =
      m.customerId != null &&
      theirs != null &&
      theirs.isNotEmpty &&
      theirs == m.name.trim();
  return CartMeta(
    orderEpoch: m.orderEpoch,
    name: drop ? '' : m.name,
    draftId: m.draftId,
    bookingId: m.bookingId,
    tableLabel: m.tableLabel,
    guestName: m.guestName,
    startedAt: m.startedAt,
    covers: m.covers,
    dineIn: m.dineIn,
  );
}

class CustomerViewsFixture {
  CustomerViewsFixture._(this._views);

  /// Parsed once per test process.
  static final CustomerViewsFixture instance = CustomerViewsFixture._(
    (jsonDecode(_coreFixture('customer_views.json'))
            as Map<String, dynamic>)['views']
        as Map<String, dynamic>,
  );

  final Map<String, dynamic> _views;

  Map<String, dynamic> _of(bool arabic) =>
      _views[arabic ? 'ar' : 'en'] as Map<String, dynamic>;

  /// Every row, most recent first, as the core sorts them.
  List<CustomerRowView> rows({bool arabic = false}) => [
    for (final r in _of(arabic)['rows'] as List<dynamic>)
      customerRowFromJson(r as Map<String, dynamic>),
  ];

  /// One customer's profile; [spendVisible] false: as a person without
  /// `customers.view` gets it (the core zeroes what they spent).
  CustomerProfileView? profile(
    String key, {
    bool arabic = false,
    bool spendVisible = true,
    int? spentMinor,
  }) {
    final p = (_of(arabic)['profiles'] as Map<String, dynamic>)[key];
    if (p == null) return null;
    final json = Map<String, dynamic>.of(p as Map<String, dynamic>);
    if (spentMinor != null) {
      json['row'] = Map<String, dynamic>.of(json['row'] as Map<String, dynamic>)
        ..['spent_minor'] = spentMinor;
    }
    if (!spendVisible) {
      json
        ..['spend_visible'] = false
        ..['avg_ticket_minor'] = 0
        ..['row'] = (Map<String, dynamic>.of(
          json['row'] as Map<String, dynamic>,
        )..['spent_minor'] = 0);
    }
    return customerProfileFromJson(json);
  }
}

String _coreFixture(String name) {
  var dir = Directory.current.absolute;
  while (true) {
    final file = File(
      '${dir.path}/rust-core/crates/madar-core/src/fixtures/$name',
    );
    if (file.existsSync()) return file.readAsStringSync();
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'core fixture $name not found above ${Directory.current.path}',
      );
    }
    dir = parent;
  }
}

CustomerView customerFromJson(Map<String, dynamic> j) => CustomerView(
  id: j['id'] as String,
  name: j['name'] as String,
  phone: j['phone'] as String?,
  phoneHint: j['phone_hint'] as String?,
  loyaltyCustomerId: j['loyalty_customer_id'] as String?,
  pending: j['pending'] as bool,
  isMember: j['is_member'] as bool,
  balanceLabel: j['balance_label'] as String?,
  source: j['source'] as String?,
);

CustomerRowView customerRowFromJson(Map<String, dynamic> j) => CustomerRowView(
  customer: customerFromJson(j['customer'] as Map<String, dynamic>),
  visits: j['visits'] as int,
  spentMinor: j['spent_minor'] as int,
  lastVisitAt: j['last_visit_at'] as String?,
  lastVisitLabel: j['last_visit_label'] as String,
  addedAt: j['added_at'] as String?,
  favorite: j['favorite'] as String?,
  tier: j['tier'] as String,
  tierLabel: j['tier_label'] as String,
  visitsLabel: j['visits_label'] as String,
  historyPending: j['history_pending'] as bool,
);

ProfileLineView _lineFromJson(Map<String, dynamic> j) => ProfileLineView(
  itemId: j['item_id'] as String,
  name: j['name'] as String,
  sizeLabel: j['size_label'] as String?,
  addons: [
    for (final a in j['addons'] as List<dynamic>)
      AddonSelection(
        addonItemId: (a as Map<String, dynamic>)['addon_item_id'] as String,
        qty: a['qty'] as int,
      ),
  ],
  doses: [],
  optionalFieldIds: [
    for (final o in j['optional_field_ids'] as List<dynamic>) o as String,
  ],
  qty: j['qty'] as int,
  words: j['words'] as String,
  available: j['available'] as bool,
);

ProfilePickView _pickFromJson(Map<String, dynamic> j) => ProfilePickView(
  id: j['id'] as String,
  name: j['name'] as String,
  count: j['count'] as int,
  sharePct: j['share_pct'] as int,
  strength: j['strength'] as String,
  strengthLabel: j['strength_label'] as String,
  detail: j['detail'] as String,
  line: j['line'] == null
      ? null
      : _lineFromJson(j['line'] as Map<String, dynamic>),
);

CustomerProfileView customerProfileFromJson(Map<String, dynamic> j) =>
    CustomerProfileView(
      row: customerRowFromJson(j['row'] as Map<String, dynamic>),
      hasHistory: j['has_history'] as bool,
      avgTicketMinor: j['avg_ticket_minor'] as int,
      sinceLabel: j['since_label'] as String,
      historyPending: j['history_pending'] as bool,
      historyNote: j['history_note'] as String,
      spendVisible: j['spend_visible'] as bool,
      lastVisitValue: j['last_visit_value'] as String,
      lastVisitCaption: j['last_visit_caption'] as String,
      lastVisitDue: j['last_visit_due'] as bool,
      usual: j['usual'] == null
          ? null
          : _lineFromJson(j['usual'] as Map<String, dynamic>),
      usualDetail: j['usual_detail'] as String,
      usualSharePct: j['usual_share_pct'] as int,
      lastOrder: [
        for (final l in j['last_order'] as List<dynamic>)
          _lineFromJson(l as Map<String, dynamic>),
      ],
      lastOrderLabel: j['last_order_label'] as String,
      topItems: [
        for (final p in j['top_items'] as List<dynamic>)
          _pickFromJson(p as Map<String, dynamic>),
      ],
      topAddons: [
        for (final p in j['top_addons'] as List<dynamic>)
          _pickFromJson(p as Map<String, dynamic>),
      ],
      insights: [
        for (final i in j['insights'] as List<dynamic>)
          ProfileInsightView(
            key: (i as Map<String, dynamic>)['key'] as String,
            text: i['text'] as String,
            tone: i['tone'] as String,
          ),
      ],
      mayEdit: j['may_edit'] as bool,
      includesLocal: j['includes_local'] as bool,
    );

/// The core's money going back and out by ways of paying, in miniature: one
/// sale of [lines], paid by [paid]. Every act asked of it is kept.
class FakeMoneyBack {
  /// Creates the stand-in.
  FakeMoneyBack({
    bool arabic = false,
    List<PaymentMethodView>? methods,
    this.lines = const [],
    this.totalMinor = 0,
    this.tipMinor = 0,
    this.paid = const [],
    this.wholeOnly,
  }) : methods =
           methods ?? (arabic ? const [_cashAr, _cardAr] : const [cash, card]);

  /// The shop's cash.
  static const cash = PaymentMethodView(
    id: 'cash',
    name: 'Cash',
    isCash: true,
    icon: 'banknote',
    color: '',
    shopCash: true,
  );

  /// The shop's card.
  static const card = PaymentMethodView(
    id: 'card',
    name: 'Card',
    isCash: false,
    icon: 'creditcard',
    color: '',
  );

  static const _cashAr = PaymentMethodView(
    id: 'cash',
    name: 'كاش',
    isCash: true,
    icon: 'banknote',
    color: '',
    shopCash: true,
  );

  static const _cardAr = PaymentMethodView(
    id: 'card',
    name: 'فيزا',
    isCash: false,
    icon: 'creditcard',
    color: '',
  );

  /// What [answer] says of a call that is not its own.
  static const Object unasked = Object();

  /// The ways the shop offers.
  final List<PaymentMethodView> methods;

  /// The sale's lines with what one unit of each gives back.
  List<(VoidableLineView, int)> lines;

  /// The sale's total and tip, and how they were paid.
  int totalMinor;
  int tipMinor;
  final List<MoneyLeg> paid;

  /// Why only the whole sale can be voided, or null.
  String? wholeOnly;

  /// The sale cannot be read on this device.
  bool unread = false;

  /// The next void, refund or pay-out fails like this.
  MadarError? refuse;

  /// The next void, refund or pay-out is answered when this completes.
  Completer<void>? sending;

  /// What a void gives back is answered when this completes, and cannot be
  /// worked out while [noDue].
  Completer<void>? dueAnswer;
  bool noDue = false;

  /// The acts asked for.
  final List<Map<Symbol, dynamic>> voids = [];
  final List<Map<Symbol, dynamic>> refunds = [];
  final List<Map<Symbol, dynamic>> payOuts = [];
  int _acts = 0;

  List<MoneyLeg> _way(int minor) {
    var left = minor;
    final out = <MoneyLeg>[];
    for (final p in paid) {
      final take = left < p.amountMinor ? left : p.amountMinor;
      if (take > 0) out.add(MoneyLeg(method: p.method, amountMinor: take));
      left -= take;
    }
    return out;
  }

  Future<void> _done(List<Map<Symbol, dynamic>> into, Invocation call) {
    into.add(call.namedArguments);
    final why = refuse;
    refuse = null;
    final wait = sending;
    sending = null;
    if (wait != null) {
      return wait.future.then((_) => why == null ? null : throw why);
    }
    return why == null ? Future<void>.value() : Future<void>.error(why);
  }

  /// The core's answer to [call], or [unasked].
  Object? answer(Invocation call) {
    final a = call.namedArguments;
    switch (call.memberName) {
      case #newAct:
        return 'act-${++_acts}';
      case #moneyWays:
        final used = a[#used] as List<String>;
        return [
          ...methods,
          for (final name in used)
            if (!methods.any((m) => m.id == name))
              PaymentMethodView(
                id: name,
                name: name,
                isCash: name == 'cash',
                icon: '',
                color: '',
                shopCash: name == 'cash' ? true : null,
              ),
        ];
      case #splitRestHere:
      case #splitAutoFill:
        final legs = a[#legs] as List<CheckoutSplit>;
        final sum = legs.fold(0, (x, l) => x + l.amountMinor);
        final due = a[#dueMinor] as int;
        if (call.memberName == #splitRestHere) {
          final own = legs
              .where((l) => l.paymentMethodId == a[#target])
              .fold(0, (x, l) => x + l.amountMinor);
          final rest = own + due - sum;
          return rest < 0 ? 0 : rest;
        }
        final typed = a[#typed] as List<String>;
        final open = legs
            .where((l) => !typed.contains(l.paymentMethodId))
            .toList();
        if (open.length != 1) return null;
        final rest = open.single.amountMinor + due - sum;
        return CheckoutSplit(
          paymentMethodId: open.single.paymentMethodId,
          amountMinor: rest < 0 ? 0 : rest,
        );
      case #voidSheet:
        if (unread) {
          return Future<VoidSheetView>.error(
            const MadarError.offline(detail: 'x'),
          );
        }
        return Future.value(
          VoidSheetView(
            lines: [for (final (l, _) in lines) l],
            wholeOnly: wholeOnly,
            touched: false,
            nothingLeft:
                lines.isNotEmpty && lines.every((l) => l.$1.leftQty == 0),
          ),
        );
      case #voidDue:
        if (noDue) {
          return Future<VoidDueView>.error(
            const MadarError.offline(detail: 'x'),
          );
        }
        final picks = a[#lines] as List<RefundLinePick>?;
        final whole = picks == null;
        final amount = whole
            ? totalMinor
            : picks.fold<int>(
                0,
                (sum, p) =>
                    sum +
                    p.qty *
                        lines
                            .firstWhere(
                              (l) => l.$1.orderItemId == p.orderItemId,
                            )
                            .$2,
              );
        final handed = amount + (whole ? tipMinor : 0);
        final due = VoidDueView(
          amountMinor: amount,
          tipMinor: whole ? tipMinor : 0,
          handedMinor: handed,
          whole: whole,
          legs: _way(handed),
        );
        final wait = dueAnswer;
        return wait == null ? Future.value(due) : wait.future.then((_) => due);
      case #refundWay:
        return Future.value(_way(a[#amountMinor] as int));
      case #voidLines:
        return _done(voids, call);
      case #refundBy:
        return _done(refunds, call);
      case #recordPayOutBy:
        return _done(payOuts, call);
      default:
        return unasked;
    }
  }
}
