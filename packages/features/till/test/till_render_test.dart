// Renders the Till to PNG so it can be LOOKED at.
//
// The Till is where a teller reconciles a drawer, and a figure that sits
// wrong on the page is a figure that gets misread at 11pm. There is no
// simulator here; `MADAR_RENDER=true` writes `build/render/till-*.png` — the
// iPad Till in light, the same offline and in the dark, a manager's Till,
// the no-till home, the close screen with a short count, and the phone in
// Arabic, mirrored. Without the flag it still builds every board and fails
// on any layout exception, which is the part CI cares about.
//
// The words in here are fixture text so the pictures read like the app; the
// app's own words come through `bridge.tr`.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show MoneyGoesBack, SplitAllocator;
import 'package:feature_till/feature_till.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _render = bool.fromEnvironment('MADAR_RENDER');

/// The iPad, landscape — the primary target.
const Size _ipad = Size(1194, 834);

/// A phone — the real fallback.
const Size _phone = Size(390, 844);

// ── The core's words ───────────────────────────────────────────────────
//
// Read from the core's own tables (`i18n.rs`), so the pictures carry the
// words a device shows and a key the core lacks shows up as a raw key.

late final Map<String, String> _en;
late final Map<String, String> _ar;

Map<String, String> _words(String src, String fnSig) {
  final start = src.indexOf(fnSig);
  if (start < 0) return const {};
  var body = src.substring(start + fnSig.length);
  final end = body.indexOf('\nfn ');
  if (end >= 0) body = body.substring(0, end);
  final arm = RegExp(r'"([a-z0-9_.]+)"\s*=>\s*(?:\{\s*)?"((?:[^"\\]|\\.)*)"');
  return {
    for (final m in arm.allMatches(body))
      m.group(1)!: m.group(2)!.replaceAll(r'\"', '"').replaceAll(r'\n', '\n'),
  };
}

void _loadWords() {
  final src = File(
    '../../../rust-core/crates/madar-core/src/i18n.rs',
  ).readAsStringSync();
  _en = _words(src, "fn en(key: &str) -> Option<&'static str> {");
  _ar = _words(src, "fn ar(key: &str) -> Option<&'static str> {");
}

// ── Fixture data ───────────────────────────────────────────────────────

const _methods = [
  CloseTillMethodView(
    method: 'Cash',
    label: 'Cash',
    isCash: true,
    systemTotalMinor: 238000,
    orderCount: 18,
  ),
  CloseTillMethodView(
    method: 'CIB – counter',
    label: 'CIB – counter',
    isCash: false,
    systemTotalMinor: 481000,
    orderCount: 24,
  ),
  CloseTillMethodView(
    method: 'InstaPay',
    label: 'InstaPay',
    isCash: false,
    systemTotalMinor: 62000,
    orderCount: 3,
  ),
];

const _branchTills = [
  BranchOpenTillView(
    tillId: 'sh-1',
    tellerId: 'u-1',
    tellerName: 'Sara',
    deviceCode: '36B',
    openedAt: '2026-09-12T15:02:00Z',
    isThisDevice: true,
    source: 'both',
  ),
  BranchOpenTillView(
    tillId: 'sh-2',
    tellerId: 'u-2',
    tellerName: 'Hany',
    deviceCode: '12A',
    deviceLabel: 'Terrace iPad',
    openedAt: '2026-09-12T14:30:00Z',
    isThisDevice: false,
    source: 'server',
  ),
];

const _elsewhere = TillElsewhereView(
  tillId: 'sh-9',
  deviceCode: '12A',
  deviceLabel: 'Terrace iPad',
  openedAt: '2026-09-12T09:10:00Z',
  source: 'server',
);

const _notice = OpenBillsNoticeView(
  openBillsCount: 4,
  openBillsAmountMinor: 128000,
  oldestOpenedAt: '2026-09-11T20:05:00Z',
  oldBillsCount: 2,
  oldBillHours: 3,
  seatedTablesCount: 3,
  since: '2026-09-11T23:40:00Z',
);

const _lastTill = LastTillWarningView(
  openBillsCount: 4,
  openBillsAmountMinor: 128000,
  seatedTablesCount: 3,
);

const _syncDone = TillOpenSyncView(
  blocked: 0,
  blockedClose: false,
  state: 'done',
  tillId: 'sh-1',
  startedAt: '2026-09-12T15:02:00Z',
  finishedAt: '2026-09-12T15:02:04Z',
  changesApplied: 12,
  pendingOutbox: 0,
);

const _latte = MenuItemView(
  kind: 'item',
  id: 'latte',
  name: 'Latte',
  basePriceMinor: 9500,
  isActive: true,
  allowedAddonIds: [],
  sizes: [],
  addonSlots: [],
  optionalFields: [],
  recipes: [],
  recipeSteps: [],
);

const _syncRunning = TillOpenSyncView(
  blocked: 0,
  blockedClose: false,
  state: 'running',
  tillId: 'sh-1',
  startedAt: '2026-09-12T15:02:00Z',
  changesApplied: 0,
  pendingOutbox: 2,
);

const _syncStale = TillOpenSyncView(
  blocked: 0,
  blockedClose: false,
  state: 'stale',
  tillId: 'sh-1',
  startedAt: '2026-09-12T15:02:00Z',
  finishedAt: '2026-09-12T15:02:09Z',
  staleReason: 'offline',
  changesApplied: 0,
  pendingOutbox: 3,
);

const _openedAt = '2026-09-12T15:02:00Z';

const _till = TillView(
  id: 'sh-1',
  branchId: 'br-1',
  tellerId: 'u-1',
  tellerName: 'Sara',
  openingCashMinor: 85000,
  openedAt: _openedAt,
  status: 'open',
  isOpen: true,
  verification: 'server',
  openedWhileAnotherOpen: false,
);

TillReportView _report({
  required bool fromServer,
  int expected = 238000,
  List<TillPersonLineView> byPerson = const [],
}) => TillReportView(
  tellerName: 'Sara',
  openedAt: _openedAt,
  printedAt: '2026-09-12T19:40:00Z',
  isOpen: true,
  // float 850 + cash sales 1,420 + paid in 200 − paid out 90
  expectedCashMinor: expected,
  openingCashMinor: 85000,
  openingCashWasEdited: false,
  totalPaymentsMinor: 623000,
  netPaymentsMinor: 623000,
  voidedAmountMinor: 0,
  refundsIssuedMinor: 0,
  refundsIssuedCashMinor: 0,
  refundsIssuedCount: 0,
  cashInRefundedSalesMinor: 0,
  cashTipsMinor: 0,
  cashMovementsNetMinor: 11000,
  cashInMinor: 20000,
  cashOutMinor: 9000,
  paymentLines: const [
    TillReportPaymentLine(
      method: 'Cash',
      isCash: true,
      orderCount: 18,
      totalMinor: 142000,
    ),
    TillReportPaymentLine(
      method: 'Card',
      isCash: false,
      orderCount: 24,
      totalMinor: 481000,
    ),
  ],
  cashMovements: const [],
  fromServer: fromServer,
  reconciliation: const [],
  verification: 'server',
  spotViews: const [],
  byPerson: byPerson,
  openedWhileAnotherOpen: false,
  serviceChargeWaivedCount: 0,
  serviceChargeWaivedMinor: 0,
  totalServiceChargeMinor: 0,
  totalTaxMinor: 0,
  voidsIssuedMinor: 0,
  voidsIssuedCashMinor: 0,
  voidsIssuedCount: 0,
  payoutsOther: const [],
);

const _movements = <CashMovementView>[
  CashMovementView(
    id: 'cm-2',
    kind: 'pay_in',
    amountMinor: 20000,
    note: 'Float top-up',
    movedByName: 'Sara',
    createdAt: '2026-09-12T16:05:00Z',
    cashMinor: 20000,
    legs: [],
  ),
  // A pay-out that says what it was for (owner, 2026-12-12).
  CashMovementView(
    id: 'cm-1',
    kind: 'pay_out',
    amountMinor: -9000,
    note: 'Blue Door',
    movedByName: 'Sara',
    createdAt: '2026-09-12T15:40:00Z',
    payoutType: 'stock_purchase',
    payoutItemName: 'Milk',
    cashMinor: -9000,
    legs: [],
  ),
];

List<OrderSummaryView> _orders({required int queued}) => [
  for (var i = 0; i < 42; i++)
    OrderSummaryView(
      id: 'o-$i',
      orderNumber: i < queued ? null : 1000 + i,
      subtotalMinor: 14000,
      taxMinor: 2000,
      totalMinor: 16000,
      paymentLabel: i.isEven ? 'Cash' : 'Card',
      status: i < queued ? 'queued' : 'completed',
      createdAt: _openedAt,
      queued: i < queued,
      tellerName: 'Sara',
      priceFlagged: false,
      displayNumber: '',
      orderType: 'dine_in',
    ),
];

const _drawers = <TillSummaryView>[
  TillSummaryView(
    id: 'sh-1',
    tellerName: 'Sara',
    openedAt: _openedAt,
    openingCashMinor: 85000,
    status: 'open',
    isOpen: true,
    verification: 'server',
    openedWhileAnotherOpen: false,
  ),
  TillSummaryView(
    id: 'sh-2',
    tellerName: 'Hany',
    openedAt: '2026-09-12T14:30:00Z',
    openingCashMinor: 85000,
    status: 'open',
    isOpen: true,
    verification: 'server',
    openedWhileAnotherOpen: false,
  ),
  TillSummaryView(
    id: 'sh-0',
    tellerName: 'Mona',
    openedAt: '2026-09-11T15:00:00Z',
    closedAt: '2026-09-11T23:10:00Z',
    openingCashMinor: 85000,
    closingDeclaredMinor: 181140,
    closingSystemMinor: 181140,
    discrepancyMinor: 0,
    status: 'closed',
    isOpen: false,
    verification: 'server',
    openedWhileAnotherOpen: false,
  ),
];

/// One till counted right, one short and one over.
final List<TillSummaryView> _counted = [
  for (final (i, d) in [0, -2500, 1000].indexed)
    TillSummaryView(
      id: 'counted-$i',
      tellerName: 'Hany',
      openedAt: '2026-09-1${i}T08:00:00Z',
      closedAt: '2026-09-1${i}T16:00:00Z',
      openingCashMinor: 20000,
      closingDeclaredMinor: 111100 * (i + 1),
      closingSystemMinor: 111100 * (i + 1) - d,
      discrepancyMinor: d,
      status: 'closed',
      isOpen: false,
      verification: 'server',
      openedWhileAnotherOpen: false,
    ),
];

/// A bridge that answers what the Till asks, from fixtures. [till] null is
/// a till with no drawer open; [online] false drives the honest tags.
class _FakeBridge implements MadarBridge {
  _FakeBridge({
    this.till = _till,
    this.role = 'teller',
    this.online = true,
    this.arabic = false,
    this.elsewhere,
    this.notice,
    this.lastTill,
    this.sync,
    this.methods = _methods,
    this.preflight,
    this.figuresVisible = true,
    this.dawamOn = true,
    this.byPerson = const [],
    this.branchTills = _branchTills,
    this.carryover,
    this.closeReport = 'show',
    this.people = const [],
    this.pastTills = _drawers,
    this.reportRefused = false,
    this.menu,
  });

  /// The menu on this device; null answers nothing.
  List<MenuItemView>? menu;

  /// The core refuses a till's report to this person.
  /// The shop's ways of paying, and every pay-out by them.
  late final money = FakeMoneyBack(arabic: arabic);

  final bool reportRefused;

  /// The branch's tills as the device lists them.
  final List<TillSummaryView> pastTills;

  /// The day stamps are read on; null: the stamp's own day.
  DateTime? today;

  /// The branch's riders, and what each still has.
  final List<RiderView> people;

  /// The core's `till_close_report()`: what the till shows after a close.
  final String closeReport;

  /// The till's sales by who served them ("Who's serving?"); empty on a
  /// till where nobody was picked.
  final List<TillPersonLineView> byPerson;

  /// The org has Dawam switched on (minor #40).
  final bool dawamOn;

  /// The person holds `till.cash_spot_check` — "may see this till's money
  /// figures" (owner, 2026-09-19).
  final bool figuresVisible;

  /// Held orders still parked on the device at close.
  final ClosePreflightView? preflight;

  /// What each close said about them.
  final List<bool> leftHeldOpen = [];

  /// The person's till is open on another device.
  final TillElsewhereView? elsewhere;

  /// Bills left open at the branch.
  final OpenBillsNoticeView? notice;

  /// Closing this till leaves the branch with none open.
  final LastTillWarningView? lastTill;

  /// The sync opening a till started.
  /// The core's answer; a test swaps it as the core would.
  TillOpenSyncView? sync;

  /// The drawer's last declared close, or null when there is none.
  final int? carryover;

  final List<BranchOpenTillView> branchTills;
  final List<CloseTillMethodView> methods;

  /// What reached the core.
  final List<List<ReconciliationInput>> closes = [];
  final List<String> forceClosed = [];
  int opens = 0;
  int syncNows = 0;

  /// How many times the till was reconciled with the server.
  int refreshTills = 0;

  /// The drawer's expected cash as the local rows hold it now, and what a
  /// manual sync landing does to them (a person's pull).
  int expectedCash = 238000;
  void Function()? onSync;

  final TillView? till;
  final String role;
  final bool online;
  final bool arabic;

  /// Money taken for a bill that was paid already.
  List<PaidTwiceView> twice = const [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #tillFiguresVisible) return figuresVisible;
    if (invocation.memberName == #tillDawamOn) return dawamOn;
    if (invocation.memberName == #listMenuItems && menu != null) {
      return Future<List<MenuItemView>>.value(menu);
    }
    if (invocation.memberName == #tillCloseReport) return closeReport;
    final back = money.answer(invocation);
    if (back != FakeMoneyBack.unasked) return back;
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final name = invocation.memberName;
    // Nothing at this till needs a manager, so the indicator stays silent.
    final review = fakeManagerActionsInvocation(invocation);
    if (review != null) return review;
    // The core's drawer and Orders decisions (till_views), in miniature.
    if (name == #paymentMethodLabel) {
      final code = invocation.namedArguments[#code] as String;
      return code.isEmpty ? code : code[0].toUpperCase() + code.substring(1);
    }
    if (name == #tillCashSalesMinor) {
      final r = invocation.namedArguments[#report] as TillReportView;
      return r.expectedCashMinor -
          r.openingCashMinor -
          r.cashInMinor +
          r.cashOutMinor;
    }
    if (name == #closeCountCheck) {
      final expected = invocation.namedArguments[#expectedMinor] as int;
      final counted = invocation.namedArguments[#countedMinor] as int?;
      final v = counted == null ? 0 : counted - expected;
      return CloseCountCheck(
        entered: counted != null,
        varianceMinor: v,
        verdict: counted == null
            ? 'pending'
            : v == 0
            ? 'matches'
            : v > 0
            ? 'over'
            : 'short',
        needsReason: counted != null && v != 0,
      );
    }
    if (name == #saleTaxInclusive) {
      final a = invocation.namedArguments;
      final before =
          (a[#subtotalMinor] as int) -
          (a[#discountMinor] as int) +
          (a[#serviceMinor] as int) +
          (a[#deliveryMinor] as int);
      return (a[#taxMinor] as int) > 0 && a[#totalMinor] == before;
    }
    if (name == #refundMethodPlan) {
      final method = invocation.namedArguments[#orderPaymentMethod] as String;
      const options = [
        PaymentMethodChoice(code: 'cash', label: 'Cash', isCash: true),
        PaymentMethodChoice(code: 'card', label: 'Card', isCash: false),
      ];
      return RefundMethodPlan(
        options: options,
        defaultCode: options
            .where((o) => o.code == method.toLowerCase())
            .firstOrNull
            ?.code,
        crossesTill: false,
      );
    }
    final open = till?.isOpen ?? false;
    // Nobody here may fix a pay-out (an older server says nothing).
    if (name == #refreshPayoutFixes) return Future<bool>.value(false);
    if (name == #tr) {
      final key = invocation.namedArguments[#key] as String? ?? '';
      return (arabic ? _ar[key] : _en[key]) ?? key;
    }
    if (name == #locale) return arabic ? 'ar' : 'en';
    String word(String key) => (arabic ? _ar[key] : _en[key]) ?? key;
    if (name == #payoutTypes) {
      return [
        for (final t in const [
          'expense',
          'stock_purchase',
          'owner_withdrawal',
          'staff_payment',
          'bank_deposit',
        ])
          PayoutTypeView(key: t, label: word('cash.payout_type.$t')),
      ];
    }
    // The core's line rule (pay_out.rs `cash_line_label`), in miniature.
    if (name == #cashLineLabel) {
      final a = invocation.namedArguments;
      final type = a[#payoutType] as String?;
      final note = (a[#note] as String).trim();
      if (type == null) return note.isEmpty ? a[#movedByName] as String : note;
      return [
        word('cash.payout_type.$type'),
        ?(a[#item] as String?),
        if (note.isNotEmpty) note,
      ].join(' · ');
    }
    final lang = arabic ? 'ar' : 'en';
    if (name == #formatMoney) {
      final a = invocation.namedArguments;
      return MadarFormat.money(
        a[#minor] as int,
        currency: a[#currency] as String,
        signed: a[#signed] as bool,
        locale: lang,
      );
    }
    if (name == #formatStamp) {
      final at = DateTime.parse(invocation.namedArguments[#rfc3339] as String);
      return MadarFormat.stamp(
        at,
        today ?? DateTime(at.year, at.month, at.day),
        locale: lang,
      );
    }
    if (name == #formatElapsedSince || name == #formatElapsed) {
      return MadarFormat.elapsed(
        const Duration(hours: 4, minutes: 38),
        locale: lang,
      );
    }
    if (name == #isRtl) return arabic;
    if (name == #appRoute) {
      return open ? AppRoute.order : AppRoute.openTill;
    }
    if (name == #currentSession) {
      return SessionSnapshot(
        userId: 'u-1',
        displayName: 'Sara',
        role: role,
        currencyCode: 'EGP',
        taxRate: 0.14,
        taxInclusive: true,
        serviceChargeRate: 0,
        serviceChargeTaxable: false,
        requireTableForOrders: true,
        online: online,
        permissionsLoaded: true,
      );
    }
    if (name == #deviceConfig) {
      return const DeviceConfigView(
        branchName: 'Zamalek St.',
        reconfiguring: false,
        configured: true,
      );
    }
    if (name == #formatTime) {
      final raw = invocation.namedArguments[#rfc3339] as String;
      final style = invocation.namedArguments[#style] as TimeStyle;
      final at = DateTime.parse(raw);
      final hm =
          '${at.hour.toString().padLeft(2, '0')}:'
          '${at.minute.toString().padLeft(2, '0')}';
      return style == TimeStyle.time ? hm : 'Sep ${at.day} · $hm';
    }
    if (name == #humanMessage) return 'Something went wrong';
    if (name == #clockSkewMinutes) return 0;
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) {
      final t = till;
      return (t?.isOpen ?? false) ? t : null;
    }
    if (name == #currentTill || name == #refreshTill) {
      if (name == #refreshTill) refreshTills += 1;
      return Future<TillView?>.value(till);
    }
    const hidden = MadarError.forbidden(resource: 'till', action: 'spot.blind');
    if (name == #tillReport) {
      if (!figuresVisible) return Future<TillReportView>.error(hidden);
      return Future<TillReportView>.value(
        _report(fromServer: online, expected: expectedCash, byPerson: byPerson),
      );
    }
    if (name == #tillReportFor) {
      if (reportRefused) return Future<TillReportView>.error(hidden);
      return Future<TillReportView>.value(
        _report(fromServer: true, expected: expectedCash, byPerson: byPerson),
      );
    }
    if (name == #listTillOrders) {
      return Future<List<OrderSummaryView>>.value(
        _orders(queued: online ? 0 : 3),
      );
    }
    if (name == #tillStatsChecked && !figuresVisible) {
      return Future<TillStatsView>.error(hidden);
    }
    if (name == #tillStats || name == #tillStatsChecked) {
      return Future<TillStatsView>.value(
        const TillStatsView(salesMinor: 623000, orderCount: 42),
      );
    }
    if (name == #listCashMovements) {
      return Future<List<CashMovementView>>.value(_movements);
    }
    if (name == #listTills) {
      return Future<List<TillSummaryView>>.value(pastTills);
    }
    if (name == #syncStatus) {
      return SyncStatusView(
        repairedTypes: const [],
        catalogFreshness: const FreshnessView(state: 'fresh'),
        blockedClose: false,
        pendingOutbox: online ? 0 : 3,
        deadOutbox: 0,
        blocked: 0,
        freshness: const FreshnessView(state: 'fresh'),
        online: online,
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
    if (name == #suggestedOpeningCashMinor) return Future<int>.value(85000);
    if (name == #openingCashCarryoverMinor) {
      return Future<int?>.value(carryover);
    }
    if (name == #refreshConnectivity) return Future<bool>.value(online);
    if (name == #lanStop || name == #logout) return Future<void>.value();
    if (name == #pendingOutboxCount) return Future<int>.value(0);
    if (name == #checkTillElsewhere) {
      return Future<TillElsewhereView?>.value(elsewhere);
    }
    if (name == #openBillsNotice) {
      return Future<OpenBillsNoticeView?>.value(notice);
    }
    if (name == #branchOpenTills) {
      return Future<List<BranchOpenTillView>>.value(branchTills);
    }
    if (name == #syncOnTillOpenStatus) return sync ?? _syncDone;
    if (name == #syncNow) {
      syncNows += 1;
      onSync?.call();
      return Future<SyncStatusView>.error(const MadarError.offline(detail: ''));
    }
    if (name == #openTill) {
      opens += 1;
      return Future<OpenTillOutcome>.value(
        OpenTillOutcome(
          till: elsewhere == null ? _till : null,
          verification: 'server',
          openElsewhere: elsewhere,
          alreadyOpen: false,
        ),
      );
    }
    if (name == #forceCloseTill) {
      forceClosed.add(invocation.namedArguments[#tillId] as String);
      return Future<void>.value();
    }
    if (name == #paidTwice) return twice;
    if (name == #closeTillPreview) {
      return Future<CloseTillPreviewView>.value(
        CloseTillPreviewView(
          till: _till,
          expectedCashMinor: 238000,
          methods: methods,
          lastTillWarning: lastTill,
          fromServer: online,
          figuresHidden: false,
        ),
      );
    }
    if (name == #riders) return people;
    if (name == #trCount) {
      return coreWordCount(
        invocation.namedArguments[#key] as String,
        invocation.namedArguments[#n] as int,
        arabic: arabic,
      );
    }
    if (name == #closePreflight) {
      return preflight ??
          const ClosePreflightView(
            heldCount: 0,
            heldTotalMinor: 0,
            held: [],
            title: '',
            body: '',
          );
    }
    if (name == #closeTill) {
      leftHeldOpen.add(invocation.namedArguments[#leaveHeldOpen] as bool);
      closes.add(
        invocation.namedArguments[#reconciliation] as List<ReconciliationInput>,
      );
      return Future<CloseTillOutcomeView>.value(
        const CloseTillOutcomeView(queued: false, reconciliation: []),
      );
    }
    return null;
  }
}

// ── Harness ────────────────────────────────────────────────────────────

Future<void> _shoot(
  WidgetTester tester, {
  required Widget screen,
  required _FakeBridge bridge,
  required Size size,
  required ThemeData theme,
  required String name,
  Future<void> Function(WidgetTester tester)? then,
  List<Override> overrides = const [],
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  await tester.pumpWidget(
    RepaintBoundary(
      key: const ValueKey('shot'),
      child: ProviderScope(
        overrides: [bridgeProvider.overrideWithValue(bridge), ...overrides],
        child: MaterialApp(
          theme: theme,
          locale: Locale(bridge.arabic ? 'ar' : 'en'),
          supportedLocales: const [Locale('en'), Locale('ar')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Directionality(
            textDirection: bridge.arabic
                ? TextDirection.rtl
                : TextDirection.ltr,
            child: screen,
          ),
        ),
      ),
    ),
  );
  // The notifiers load on a microtask and the skeletons animate, so this is
  // a few frames rather than a pumpAndSettle.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
  if (then != null) await then(tester);
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  if (!_render) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/render')..createSync(recursive: true);
    File(
      '${dir.path}/till-$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// The words inside [within] that do not show whole.
List<String> _cutIn(WidgetTester t, Finder within) => [
  for (final p in t.renderObjectList<RenderParagraph>(
    find.descendant(of: within, matching: find.byType(RichText)),
  ))
    if (p.didExceedMaxLines ||
        p.size.height + 1 < p.getMinIntrinsicHeight(p.size.width) ||
        (p.maxLines == 1 &&
            p.size.width + 1 < p.getMaxIntrinsicWidth(double.infinity)))
      p.text.toPlainText(),
];

/// Loads the design system's Plex faces so the boards render real type —
/// without them the test binding's block font hides everything the picture
/// is for. The family name carries the package prefix because the styles do.
Future<void> _loadFonts() async {
  const cuts = ['Regular', 'Medium', 'SemiBold', 'Bold'];
  for (final family in [MadarType.fontFamily, MadarType.monoFamily]) {
    final loader = FontLoader('packages/${MadarType.fontPackage}/$family');
    for (final cut in cuts) {
      final file = File('../../design_system/assets/fonts/$family-$cut.ttf');
      loader.addFont(file.readAsBytes().then<ByteData>(ByteData.sublistView));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(() async {
    _loadWords();
    await _loadFonts();
  });

  // Pull to refresh: the manual sync, then the drawer re-read, so a movement
  // another till made shows without waiting for a tick.
  Future<void> pull(WidgetTester tester) async {
    final box = tester.getRect(find.byType(RefreshIndicator).first);
    await tester.flingFrom(
      Offset(box.left + 40, box.top + 24),
      const Offset(0, 400),
      1200,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  for (final (tag, size) in [('phone', _phone), ('ipad', _ipad)]) {
    testWidgets('a pull on the Till ($tag) syncs and re-reads the drawer', (
      tester,
    ) async {
      final bridge = _FakeBridge();
      await _shoot(
        tester,
        screen: TillScreen(onOpenOrders: () {}),
        bridge: bridge,
        size: size,
        theme: MadarTheme.light(),
        name: 'pull-$tag',
      );
      expect(find.text('EGP 2,380.00'), findsOneWidget);
      final before = bridge.syncNows;
      bridge.onSync = () => bridge.expectedCash = 250000;

      await pull(tester);

      expect(bridge.syncNows, before + 1, reason: 'one manual sync per pull');
      expect(find.text('EGP 2,500.00'), findsOneWidget);
      expect(find.text('EGP 2,380.00'), findsNothing);
    });
  }

  testWidgets('a pull on the till report syncs and re-reads it', (
    tester,
  ) async {
    final bridge = _FakeBridge();
    await _shoot(
      tester,
      screen: const Scaffold(body: TillReportSheet()),
      bridge: bridge,
      size: _phone,
      theme: MadarTheme.light(),
      name: 'report-pull',
    );
    expect(find.text('EGP 2,380.00'), findsWidgets);
    bridge.onSync = () => bridge.expectedCash = 250000;

    await pull(tester);

    expect(bridge.syncNows, 1, reason: 'one manual sync per pull');
    expect(find.text('EGP 2,500.00'), findsWidgets);
    expect(find.text('EGP 2,380.00'), findsNothing);
  });

  // "Who's serving?": the Z report splits the sales by the person picked,
  // and says nothing of it on a till where nobody was.
  // "Who's serving?": the Z report splits the sales by the person picked,
  // and says nothing of it on a till where nobody was.
  testWidgets('a till where nobody was picked has no Sales by person', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const Scaffold(body: TillReportSheet()),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'report-no-people',
    );
    expect(find.text(coreWord('till.payment_methods')), findsOneWidget);
    expect(
      find.text(coreWord('till.z_by_person'), skipOffstage: false),
      findsNothing,
    );
  });

  testWidgets('the report splits the sales by the person picked', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const Scaffold(body: TillReportSheet()),
      bridge: _FakeBridge(
        byPerson: const [
          TillPersonLineView(
            personId: 'u-mona',
            name: 'Mona',
            orderCount: 2,
            totalMinor: 400000,
            tipsMinor: 2000,
          ),
          TillPersonLineView(
            personId: 'u-gone',
            name: '—',
            orderCount: 1,
            totalMinor: 223000,
            tipsMinor: 0,
          ),
        ],
      ),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'report-by-person',
    );
    expect(
      find.text(coreWord('till.z_by_person'), skipOffstage: false),
      findsOneWidget,
    );
    expect(find.text('Mona', skipOffstage: false), findsOneWidget);
    expect(find.text('—', skipOffstage: false), findsWidgets);
    expect(find.text('EGP 4,000.00', skipOffstage: false), findsWidgets);
  });

  testWidgets('the Till on an iPad, mid-shift', (tester) async {
    await _shoot(
      tester,
      screen: TillScreen(onOpenOrders: () {}),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad',
    );
    // The screen's name, never the till's: that is data, in the top bar.
    expect(find.text('Till'), findsOneWidget);
    expect(find.text('Till 1'), findsNothing);
    expect(find.text('EGP 2,380.00'), findsOneWidget);
    // The pay-out form is its own page now; the Till shows the ledger.
    expect(find.byType(CashInOutPanel), findsNothing);
    expect(find.byType(CashLedger), findsOneWidget);
    // Cash spot replaces the X preview (owner design 2026-09-16 item 5).
    expect(find.text('Preview X report'), findsNothing);
  });

  // Minor #40: with Dawam off the Till still offered "Clock in/out", and the
  // server refused it. Off, the row is gone; on, it is there.
  testWidgets('with Dawam off the Till has no Clock in/out', (tester) async {
    for (final on in [true, false]) {
      await _shoot(
        tester,
        screen: TillScreen(onOpenOrders: () {}),
        bridge: _FakeBridge(dawamOn: on),
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'dawam-$on',
      );
      expect(
        find.text('Clock in/out'),
        on ? findsOneWidget : findsNothing,
        reason: 'Dawam on: $on',
      );
    }
  });

  testWidgets('without till.cash_spot_check the Till shows ONE hidden panel', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: TillScreen(onOpenOrders: () {}),
      bridge: _FakeBridge(figuresVisible: false),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-figures-hidden',
    );
    // The one panel, and nothing it stands in for.
    expect(find.byType(FiguresHiddenPanel), findsOneWidget);
    expect(find.text('EGP 2,380.00'), findsNothing, reason: 'cash in till');
    expect(find.text('EGP 6,230.00'), findsNothing, reason: 'sales total');
    expect(find.text('\u2066420\u2069'), findsNothing, reason: 'net');
    expect(find.text('\u206642\u2069'), findsNothing, reason: 'order count');
    // The drawer itself, its ledger rows and Cash spot are all still here.
    expect(find.byType(CashLedger), findsOneWidget);
    expect(find.text('Cash spot'), findsWidgets);
  });

  testWidgets('the Till offline, in the dark', (tester) async {
    await _shoot(
      tester,
      screen: TillScreen(onOpenOrders: () {}),
      bridge: _FakeBridge(online: false),
      size: _ipad,
      theme: MadarTheme.dark(),
      name: 'ipad-dark-offline',
    );
    // Both cards say where their figures stand.
    expect(find.text('\u20663\u2069 queued'), findsOneWidget);
    expect(find.text('Offline'), findsOneWidget);
  });

  testWidgets("a manager's Till lists every drawer", (tester) async {
    await _shoot(
      tester,
      screen: TillScreen(onOpenOrders: () {}),
      bridge: _FakeBridge(role: 'branch_manager'),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-manager',
    );
    expect(find.text('Hany'), findsWidgets);
    expect(find.text('Mona'), findsOneWidget);
    expect(find.text('Drawers'), findsOneWidget);
  });

  testWidgets('a teller does not see the drawers', (tester) async {
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-teller-unwired',
    );
    expect(find.byType(DrawersCard), findsNothing);
    // Unwired Orders row: the count is there, the chevron is not.
    expect(
      find.widgetWithText(MadarListRow, _en['till.orders_this_shift']!),
      findsOneWidget,
    );
  });

  testWidgets('no shift: the Till is the open-shift card', (tester) async {
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: _FakeBridge(till: null),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-no-shift',
    );
    expect(
      find.widgetWithText(MadarButton, _en['till.open_button']!),
      findsOneWidget,
    );
    expect(find.byType(CashInOutPanel), findsNothing);
    // The carry-over from the last close is the count until edited.
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, '850');
  });

  testWidgets('opening on a tablet: the count beside the person, a changed '
      'count goes back to the last close in one tap', (tester) async {
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: _FakeBridge(till: null, carryover: 85000),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-opening-differs',
      then: (tester) async {
        await tester.enterText(find.byType(TextField).first, '900');
        await tester.pump(const Duration(milliseconds: 100));
      },
    );
    final open = find.widgetWithText(MadarButton, _en['till.open_button']!);
    final wrongPerson = find.widgetWithText(
      MadarButton,
      _en['till.switch_teller']!,
    );
    expect(wrongPerson, findsOneWidget);
    expect(
      tester.getRect(wrongPerson).left,
      greaterThan(tester.getRect(open).right),
      reason: 'two panes, not one narrow column',
    );
    expect(find.text(_en['till.opening_reason_hint']!), findsOneWidget);

    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is MadarGlyphTile && w.glyph == MadarGlyph.undo,
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, '850');
    expect(find.text(_en['till.opening_reason_hint']!), findsNothing);
  });

  // Owner, 2026-12-05: "enter doesn't work for like the open till button".
  testWidgets('no shift on a computer: Enter opens the till, from the count '
      'and from anywhere on the card', (tester) async {
    final bridge = _FakeBridge(till: null);
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-no-shift-enter',
    );
    // The count, typed in: its Return opens the till.
    await tester.showKeyboard(find.byType(TextField).first);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    expect(bridge.opens, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('no shift on a computer: Enter with no field focused opens '
      'the till', (tester) async {
    final bridge = _FakeBridge(till: null);
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-no-shift-enter-key',
    );
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(bridge.opens, 1);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('no shift, a manager still sees the drawers', (tester) async {
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: _FakeBridge(till: null, role: 'branch_manager'),
      size: _phone,
      theme: MadarTheme.light(),
      name: 'phone-no-shift-manager',
    );
    expect(
      find.widgetWithText(MadarButton, _en['till.open_button']!),
      findsOneWidget,
    );
    expect(find.byType(DrawersCard), findsOneWidget);
  });

  testWidgets('beside the opening count, each drawer still says when it '
      'opened in full', (tester) async {
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: _FakeBridge(till: null, role: 'branch_manager')
        ..today = DateTime(2026, 12, 29),
      // The room the till has beside its rail on a landscape tablet.
      size: const Size(1106, 834),
      theme: MadarTheme.light(),
      name: 'ipad-no-shift-manager',
    );
    final lines = find.descendant(
      of: find.byType(DrawersCard),
      matching: find.textContaining(_en['till.opened_at']!),
    );
    expect(lines, findsWidgets);
    for (final e in lines.evaluate()) {
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.byElementPredicate((x) => x == e),
          matching: find.byType(RichText),
        ),
      );
      expect(text.didExceedMaxLines, isFalse, reason: text.text.toPlainText());
    }
  });

  // Where the branch hides the close report from this person, no list says
  // what the close kept back: a counted till is closed, with its count, and
  // carries no verdict and no coloured edge. Whoever may see the report reads
  // everything. The core answers from this device, so both hold offline.
  for (final arabic in [false, true]) {
    for (final online in [true, false]) {
      for (final rule in ['hide', 'show']) {
        for (final (list, screen, open) in [
          ('Drawers on Open till', const TillScreen(), false),
          ('Drawers on the Till', const TillScreen(), true),
          ('Past tills', const TillHistoryScreen(), true),
        ]) {
          testWidgets('$list, report $rule, ${arabic ? 'ar' : 'en'}, '
              '${online ? 'online' : 'offline'}', (tester) async {
            final words = arabic ? _ar : _en;
            await _shoot(
              tester,
              overrides: [
                tillConnectionOverride(
                  online ? kOnlineConnection : kOfflineConnection,
                ),
              ],
              screen: screen,
              bridge: _FakeBridge(
                till: open ? _till : null,
                role: 'branch_manager',
                closeReport: rule,
                arabic: arabic,
                online: online,
                pastTills: _counted,
              ),
              // Tall: every row is built.
              size: const Size(1194, 2400),
              theme: MadarTheme.light(),
              name: 'verdict',
            );
            final shown = rule == 'show';
            for (final verdict in ['balanced', 'short', 'over']) {
              expect(
                find.text(words['tills.$verdict']!),
                shown ? findsOneWidget : findsNothing,
                reason: verdict,
              );
            }
            expect(
              find.text(words['tills.closed']!),
              shown ? findsNothing : findsNWidgets(3),
            );
            // The report, on screen or printed, goes with the verdict.
            final report =
                words[list == 'Past tills'
                    ? 'till.report_title'
                    : 'till.print_report']!;
            expect(
              find.byWidgetPredicate(
                (w) => w is MadarGlyphTile && w.semanticLabel == report,
              ),
              shown ? findsAtLeastNWidgets(3) : findsNothing,
            );
            if (!shown && list != 'Past tills') {
              await tester.tap(find.textContaining('1,111.00'));
              await tester.pump(const Duration(seconds: 1));
              expect(find.byType(TillReportSheet), findsNothing);
            }
            // The count itself is always there.
            for (final counted in ['1,111.00', '2,222.00', '3,333.00']) {
              expect(find.textContaining(counted), findsOneWidget);
            }
            // How much it was out by, which Past tills has a column for.
            if (list == 'Past tills') {
              for (final out in ['25.00', '10.00']) {
                expect(
                  find.textContaining(out),
                  shown ? findsOneWidget : findsNothing,
                  reason: out,
                );
              }
            }
            // The edge: the short one's and the over one's, or none.
            final light = MadarTheme.light().extension<MadarColors>()!;
            final edges = tester
                .widgetList<ColoredBox>(find.byType(ColoredBox))
                .map((b) => b.color)
                .where((c) => c == light.danger || c == light.warning);
            expect(edges.length, shown ? 2 : 0);
          });
        }
      }
    }
  }

  // The server leaves the figures out for a person the report is hidden from,
  // and this device may not have heard the rule yet. A till without them is
  // closed, with its count: never Balanced, and a refused report says why.
  for (final arabic in [false, true]) {
    for (final (list, screen, button) in [
      ('Drawers', const TillScreen(), 'till.print_report'),
      ('Past tills', const TillHistoryScreen(), 'till.report_title'),
    ]) {
      testWidgets('$list, figures left out while the rule still says show, '
          '${arabic ? 'ar' : 'en'}', (tester) async {
        final words = arabic ? _ar : _en;
        await _shoot(
          tester,
          screen: screen,
          bridge: _FakeBridge(
            role: 'branch_manager',
            arabic: arabic,
            reportRefused: true,
            pastTills: [
              for (final s in _counted)
                TillSummaryView(
                  id: s.id,
                  tellerName: s.tellerName,
                  openedAt: s.openedAt,
                  closedAt: s.closedAt,
                  openingCashMinor: s.openingCashMinor,
                  closingDeclaredMinor: s.closingDeclaredMinor,
                  status: s.status,
                  isOpen: s.isOpen,
                  verification: s.verification,
                  openedWhileAnotherOpen: s.openedWhileAnotherOpen,
                ),
            ],
          ),
          size: const Size(1194, 2400),
          theme: MadarTheme.light(),
          name: 'figures-left-out',
        );
        expect(find.text(words['tills.closed']!), findsNWidgets(3));
        for (final verdict in ['balanced', 'short', 'over']) {
          expect(find.text(words['tills.$verdict']!), findsNothing);
        }
        for (final counted in ['1,111.00', '2,222.00', '3,333.00']) {
          expect(find.textContaining(counted), findsOneWidget);
        }
        final light = MadarTheme.light().extension<MadarColors>()!;
        expect(
          tester
              .widgetList<ColoredBox>(find.byType(ColoredBox))
              .where(
                (b) => b.color == light.danger || b.color == light.warning,
              ),
          isEmpty,
        );

        final container = ProviderScope.containerOf(
          tester.element(find.byType(screen.runtimeType)),
        );
        await tester.tap(
          find
              .byWidgetPredicate(
                (w) => w is MadarGlyphTile && w.semanticLabel == words[button],
              )
              .last,
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.byType(TillReportSheet), findsNothing);
        expect(
          container.read(appToastProvider)?.text,
          words['till.closed_blind_note'],
        );
        await tester.pump(const Duration(seconds: 5));
      });
    }

    testWidgets('a report refused right after the close says who has it, '
        '${arabic ? 'ar' : 'en'}', (tester) async {
      final words = arabic ? _ar : _en;
      await _shoot(
        tester,
        screen: const Scaffold(
          body: TillReportSheet(tillId: 'sh-1', closed: true),
        ),
        bridge: _FakeBridge(arabic: arabic, reportRefused: true),
        size: const Size(1040, 800),
        theme: MadarTheme.light(),
        name: 'report-refused',
      );
      expect(find.text(words['till.closed_blind_note']!), findsOneWidget);
      expect(find.text(words['spot.blind']!), findsNothing);
    });
  }

  // What a narrow pane, a small phone or large letters must never cut or
  // overflow: every word named here is read whole.
  for (final (label, screen, open, size, letters, arabic, whole) in [
    (
      'the order count on the Till, in Arabic',
      const TillScreen(),
      true,
      const Size(1106, 834),
      1.0,
      true,
      ['42'],
    ),
    (
      'the open tills and the person on a small phone',
      const TillScreen(),
      false,
      const Size(320, 568),
      1.3,
      false,
      ['Sara', 'open since'],
    ),
    (
      'what a cash movement was for, beside the form',
      const CashMovementsScreen(),
      true,
      const Size(1000, 600),
      1.0,
      false,
      ['Blue Door'],
    ),
    (
      'when a past till opened, on a narrow tablet',
      const TillHistoryScreen(),
      true,
      const Size(1000, 600),
      1.0,
      false,
      ['Sep 12', 'Sep 11'],
    ),
    (
      'when a past till opened, and for how long, on a phone',
      const TillHistoryScreen(),
      true,
      _phone,
      1.0,
      false,
      ['Sep 12', 'Sep 11'],
    ),
    (
      'Till closed on a small phone, large letters',
      const Scaffold(
        body: TillClosedSheet(countedMinor: 123456789, till: _till),
      ),
      true,
      const Size(320, 568),
      1.6,
      false,
      ['Opened', 'Sep 12'],
    ),
    (
      'Till closed in a short window, the largest letters, in Arabic',
      const Scaffold(
        body: TillClosedSheet(countedMinor: 123456789, till: _till),
      ),
      true,
      const Size(1000, 600),
      2.0,
      true,
      ['سبتمبر'],
    ),
  ]) {
    testWidgets('whole at x$letters: $label', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = letters;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _shoot(
        tester,
        screen: screen,
        bridge: _FakeBridge(
          till: open ? _till : null,
          arabic: arabic,
          role: 'branch_manager',
        )..today = DateTime(2026, 12, 29),
        size: size,
        theme: MadarTheme.light(),
        name: 'whole',
      );
      final lines = tester.renderObjectList<RenderParagraph>(
        find.byType(RichText),
      );
      for (final word in whole) {
        final said = lines.where((p) => p.text.toPlainText().contains(word));
        expect(said, isNotEmpty, reason: '$word is on screen');
        for (final p in said) {
          expect(p.didExceedMaxLines, isFalse, reason: p.text.toPlainText());
        }
      }
    });
  }

  testWidgets('the Till on a phone, in Arabic', (tester) async {
    await _shoot(
      tester,
      screen: TillScreen(onOpenOrders: () {}),
      bridge: _FakeBridge(arabic: true),
      size: _phone,
      theme: MadarTheme.light(),
      name: 'phone-ar',
    );
    expect(find.byType(CashInOutPanel), findsNothing);
    expect(find.text(_ar['till.title']!), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(MadarButton, _ar['till.close_title']!),
      300,
    );
  });

  testWidgets('close shift on an iPad, short by 20', (tester) async {
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'close-ipad',
      then: (tester) async {
        await tester.enterText(find.byType(TextField).first, '2360');
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    expect(find.text('Short by'), findsOneWidget);
    expect(find.text('EGP 20.00'), findsOneWidget);
    expect(find.text('reason required'), findsOneWidget);
    expect(find.text('Why is it short?'), findsOneWidget);
    // The arithmetic closes on the expected figure.
    expect(find.text('+EGP 1,420.00'), findsOneWidget);
  });

  // Money taken twice is in the drawer: the close says how much and why, and
  // goes on as ever.
  for (final arabic in [false, true]) {
    testWidgets('close with money taken twice, arabic $arabic', (tester) async {
      final words = arabic ? _ar : _en;
      final short = words['bill.paid_twice_close']!.replaceAll(
        '{amount}',
        'EGP 171.00',
      );
      PaidTwiceView one(String id, int cash, String till) => PaidTwiceView(
        id: id,
        tillId: till,
        certain: true,
        amountMinor: 17100,
        cashMinor: cash,
        words: short,
        short: short,
        who: '',
      );
      await _shoot(
        tester,
        screen: const CloseTillScreen(),
        bridge: _FakeBridge(arabic: arabic)
          ..twice = [
            one('a', 17100, _till.id),
            // By card, or in another drawer: nothing to count here.
            one('b', 0, _till.id),
            one('c', 17100, 'another'),
          ],
        size: _phone,
        theme: MadarTheme.light(),
        name: 'close-paid-twice-${arabic ? 'ar' : 'en'}',
      );
      expect(find.text(short), findsOneWidget);
      expect(
        tester
            .widgetList<MadarButton>(find.byType(MadarButton))
            .any((b) => b.label == words['till.close_title']),
        isTrue,
      );
    });
  }

  testWidgets('close shift on a phone, drawer matches', (tester) async {
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: _FakeBridge(),
      size: _phone,
      theme: MadarTheme.light(),
      name: 'close-phone',
      then: (tester) async {
        await tester.enterText(find.byType(TextField).first, '2380');
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    expect(find.text('Drawer matches'), findsOneWidget);
    expect(find.text('reason required'), findsNothing);
  });

  for (final (label, arabic) in [('en', false), ('ar', true)]) {
    testWidgets('"reason required" goes as the reason is typed, $label', (
      tester,
    ) async {
      await _shoot(
        tester,
        screen: const CloseTillScreen(),
        bridge: _FakeBridge(arabic: arabic),
        size: const Size(1280, 720),
        theme: MadarTheme.light(),
        name: 'close-reason-$label-before',
        then: (tester) async {
          await tester.enterText(find.byType(TextField).first, '2300');
          await tester.pump(const Duration(milliseconds: 300));
        },
      );
      final asks = find.text((arabic ? _ar : _en)['till.reason_required']!);
      expect(asks, findsOneWidget);
      await tester.enterText(find.byType(TextField).at(1), 'broken note');
      await tester.pump(const Duration(milliseconds: 300));
      expect(asks, findsNothing);
      await _capture(tester, 'close-reason-$label-after');
      await tester.enterText(find.byType(TextField).at(1), ' ');
      await tester.pump(const Duration(milliseconds: 300));
      expect(asks, findsOneWidget);
    });
  }

  testWidgets('cash in / out on a phone, in Arabic', (tester) async {
    await _shoot(
      tester,
      screen: const CashMovementsScreen(),
      bridge: _FakeBridge(arabic: true),
      size: _phone,
      theme: MadarTheme.light(),
      name: 'cash-phone-ar',
    );
    // Record is disabled until there is an amount AND a note.
    final record = tester.widget<MadarButton>(
      find.widgetWithText(MadarButton, 'تسجيل السحب'),
    );
    expect(record.enabled, isFalse);
  });

  // Owner, 2026-12-12: a pay-out says what it was for. Five chips, none
  // picked, Record off until one is; a stock purchase may name its item. The
  // movement list reads the type (and item) of a typed pay-out.
  for (final (label, arabic) in [('en', false), ('ar', true)]) {
    testWidgets('a pay-out asks what it was for, $label', (tester) async {
      String w(String key) => (arabic ? _ar[key] : _en[key])!;
      await _shoot(
        tester,
        screen: const CashMovementsScreen(),
        bridge: _FakeBridge(arabic: arabic),
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'cash-payout-type-$label',
      );
      // The section header shows its label as written.
      expect(find.text(w('cash.payout_type')), findsOneWidget);
      for (final t in [
        'expense',
        'stock_purchase',
        'owner_withdrawal',
        'staff_payment',
        'bank_deposit',
      ]) {
        expect(find.text(w('cash.payout_type.$t')), findsOneWidget, reason: t);
      }
      // A typed pay-out in the list leads with its type and item.
      expect(
        find.textContaining(
          '${w('cash.payout_type.stock_purchase')} · Milk · Blue Door',
        ),
        findsOneWidget,
      );
      expect(find.text(w('cash.payout_item')), findsNothing);

      await tester.tap(find.text(w('cash.payout_type.stock_purchase')).first);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(w('cash.payout_item')), findsOneWidget);
      expect(find.text(w('cash.payout_item_none')), findsOneWidget);
      await _capture(tester, 'cash-payout-type-$label-picked');
    });
  }

  // The Charge sheet's tiles and split on a pay-out: cash is picked already,
  // and what goes another way is shown on the ledger.
  for (final (size, tag) in [(_ipad, 'ipad'), (_phone, 'phone')]) {
    for (final arabic in [false, true]) {
      final lang = arabic ? 'ar' : 'en';
      testWidgets('a pay-out by two ways, $tag $lang', (tester) async {
        String w(String key) => (arabic ? _ar[key] : _en[key])!;
        final bridge = _FakeBridge(arabic: arabic);
        Future<void> frames() async {
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 600));
        }

        await _shoot(
          tester,
          screen: const CashMovementsScreen(),
          bridge: bridge,
          size: size,
          theme: MadarTheme.light(),
          name: 'cash-payout-ways-$tag-$lang',
        );
        expect(find.text(w('cash.paid_by')), findsOneWidget);
        await tester.enterText(find.byType(EditableText).first, '50');
        await frames();
        await tester.ensureVisible(find.text(w('order.split_payment')));
        await tester.tap(find.text(w('order.split_payment')));
        await frames();
        final split = find.byType(SplitAllocator);
        await tester.enterText(
          find.descendant(of: split, matching: find.byType(EditableText)).first,
          '20',
        );
        await frames();
        await tester.ensureVisible(split);
        await frames();
        await _capture(tester, 'cash-payout-ways-$tag-$lang-split');
        // Pay-in is as it was: nothing to pick.
        await tester.ensureVisible(find.text(w('cash.pay_in')).first);
        await tester.tap(find.text(w('cash.pay_in')).first);
        await frames();
        expect(find.byType(MoneyGoesBack), findsNothing);
      });
    }
  }

  // At the largest text a till offers no word of a pay-out is cut.
  for (final arabic in [false, true]) {
    final lang = arabic ? 'ar' : 'en';
    testWidgets('large text cuts no button of a pay-out, $lang', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      String w(String key) => (arabic ? _ar[key] : _en[key])!;
      Future<void> frames() async {
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 600));
      }

      await _shoot(
        tester,
        screen: const CashMovementsScreen(),
        bridge: _FakeBridge(arabic: arabic),
        size: _phone,
        theme: MadarTheme.light(),
        name: 'cash-payout-large-text-$lang',
      );
      await tester.enterText(find.byType(EditableText).first, '50');
      await frames();
      await tester.ensureVisible(find.text(w('order.split_payment')));
      await tester.tap(find.text(w('order.split_payment')));
      await frames();
      await tester.ensureVisible(find.byType(SplitAllocator));
      await frames();
      await _capture(tester, 'cash-payout-large-text-$lang-split');
      final record = find.widgetWithText(MadarButton, w('cash.record_pay_out'));
      expect(record, findsOneWidget);
      expect(_cutIn(tester, record), isEmpty);
      expect(_cutIn(tester, find.byType(MoneyGoesBack)), isEmpty);
      expect(_cutIn(tester, find.byType(PayoutTypeChips)), isEmpty);
      await tester.ensureVisible(record);
      await frames();
      await _capture(tester, 'cash-payout-large-text-$lang-end');
      final advance = find.widgetWithText(MadarRow, w('cash.expense_advance'));
      expect(_cutIn(tester, advance), isEmpty);
    });
  }

  // ── Tills rework flows ────────────────────────────────────────────────

  Future<void> tapButton(WidgetTester tester, String label) async {
    final button = find.widgetWithText(MadarButton, label).last;
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> typeInto(WidgetTester tester, Key key, String text) async {
    final field = find.descendant(
      of: find.byKey(key),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(field);
    await tester.pump();
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 100));
  }

  for (final (label, size, arabic, dark) in [
    ('ipad', _ipad, false, false),
    ('ipad-ar-dark', _ipad, true, true),
    // The iPad 9th generation, both ways, and an 8" Android.
    ('ipad9', const Size(1080, 810), false, false),
    ('ipad9-ar', const Size(1080, 810), true, false),
    ('ipad9p-ar', const Size(810, 1080), true, false),
    ('tab8', const Size(800, 1280), false, false),
    ('lenovo', const Size(1280, 800), false, false),
    ('lenovo-ar-dark', const Size(1280, 800), true, true),
    ('phone', _phone, false, true),
    ('phone-ar', _phone, true, false),
  ]) {
    testWidgets('open till, blocked elsewhere + bills left open, $label', (
      tester,
    ) async {
      await _shoot(
        tester,
        screen: const TillScreen(),
        bridge: _FakeBridge(
          till: null,
          arabic: arabic,
          role: 'branch_manager',
          elsewhere: _elsewhere,
          notice: _notice,
          sync: _syncStale,
        ),
        size: size,
        theme: dark ? MadarTheme.dark() : MadarTheme.light(),
        name: 'open-blocked-$label',
      );
      expect(find.byType(TillElsewherePanel), findsOneWidget);
      expect(find.byType(OpenBillsNoticeBanner), findsOneWidget);
    });

    testWidgets('close till with payment checks, $label', (tester) async {
      await _shoot(
        tester,
        screen: const CloseTillScreen(),
        bridge: _FakeBridge(arabic: arabic),
        size: size,
        theme: dark ? MadarTheme.dark() : MadarTheme.light(),
        name: 'close-checks-$label',
        then: (tester) async {
          await tester.enterText(find.byType(TextField).first, '2380');
          await tester.pump(const Duration(milliseconds: 100));
          final words = arabic ? _ar : _en;
          final disagree = find
              .widgetWithText(MadarButton, words['till.reconcile_disagree']!)
              .first;
          await tester.ensureVisible(disagree);
          await tester.pump();
          await tester.tap(disagree);
          await tester.pump(const Duration(milliseconds: 300));
          await typeInto(
            tester,
            const ValueKey('declared-CIB – counter'),
            '4700',
          );
          await tester.pump(const Duration(milliseconds: 100));
          await tester.ensureVisible(
            find.byKey(const ValueKey('declared-CIB – counter')),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
        },
      );
      expect(find.byType(MadarSegmented<String>), findsNWidgets(2));
    });

    testWidgets('the Till with the branch open tills, $label', (tester) async {
      await _shoot(
        tester,
        screen: TillScreen(onOpenOrders: () {}),
        bridge: _FakeBridge(arabic: arabic, notice: _notice),
        size: size,
        theme: dark ? MadarTheme.dark() : MadarTheme.light(),
        name: 'branch-tills-$label',
        then: (tester) async {
          await tester.scrollUntilVisible(
            find.text('Hany'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.pump(const Duration(milliseconds: 300));
        },
      );
      expect(find.text('Hany'), findsOneWidget);
    });
  }

  testWidgets('open_till_screen_shows_open_elsewhere_panel', (tester) async {
    final teller = _FakeBridge(till: null, elsewhere: _elsewhere);
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: teller,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'flow-elsewhere-teller',
    );
    expect(find.text(_en['till.open_elsewhere_title']!), findsOneWidget);
    // In the sentence, and named with since when under it.
    expect(
      find.descendant(
        of: find.byType(TillElsewherePanel),
        matching: find.textContaining('Terrace iPad'),
      ),
      findsNWidgets(2),
    );
    // Opening here is off, and a teller gets no force close.
    final open = tester.widget<MadarButton>(
      find.widgetWithText(MadarButton, _en['till.open_button']!),
    );
    expect(open.enabled, isFalse);
    expect(
      find.widgetWithText(MadarButton, _en['till.force_close_elsewhere']!),
      findsNothing,
    );
  });

  testWidgets('a manager force-closes the till open elsewhere', (tester) async {
    final manager = _FakeBridge(
      till: null,
      elsewhere: _elsewhere,
      role: 'branch_manager',
    );
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: manager,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'flow-elsewhere-manager',
    );
    await tapButton(tester, _en['till.force_close_elsewhere']!);
    // A confirm first; nothing is closed until it is answered.
    expect(manager.forceClosed, isEmpty);
    await tapButton(tester, _en['till.force_close_elsewhere']!);
    expect(manager.forceClosed, ['sh-9']);
  });

  // P1: a person the core signed out because a manager removed their account
  // leaves their drawer open on THIS device. It never blocks the next person,
  // and a manager closes it from the branch's open tills; the signed-in
  // person's own till here still closes the ordinary way.
  testWidgets('a manager closes a till left open here by someone signed out', (
    tester,
  ) async {
    final manager = _FakeBridge(
      role: 'branch_manager',
      branchTills: const [
        BranchOpenTillView(
          tillId: 'sh-gone',
          tellerId: 'u-9',
          tellerName: 'Mona',
          deviceCode: '36B',
          openedAt: '2026-09-12T08:00:00Z',
          isThisDevice: true,
          source: 'both',
        ),
        ..._branchTills,
      ],
    );
    await _shoot(
      tester,
      screen: TillScreen(onOpenOrders: () {}),
      bridge: manager,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'branch-tills-signed-out',
      then: (tester) async {
        await tester.scrollUntilVisible(
          find.text('Mona').last,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    final close = find.widgetWithText(
      MadarButton,
      _en['till.force_close_elsewhere']!,
    );
    // Mona's (here, someone else's) and Hany's (another device); none on
    // the manager's own till.
    expect(close, findsNWidgets(2));
    await tester.ensureVisible(close.first);
    await tester.pump();
    await tester.tap(close.first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(manager.forceClosed, isEmpty, reason: 'a confirm first');
    await tapButton(tester, _en['till.force_close_elsewhere']!);
    expect(manager.forceClosed, ['sh-gone']);
  });

  testWidgets('open_till_screen_shows_open_bills_banner', (tester) async {
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: _FakeBridge(till: null, notice: _notice),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'flow-bills-banner',
    );
    expect(find.byType(OpenBillsNoticeBanner), findsOneWidget);
    // The count, and the old ones against the branch's hours.
    final banner = tester.widget<NoticeBanner>(
      find.descendant(
        of: find.byType(OpenBillsNoticeBanner),
        matching: find.byType(NoticeBanner),
      ),
    );
    expect(banner.text, contains(MadarFormat.ltr('4')));
    expect(banner.text, contains(MadarFormat.ltr('2')));
    expect(banner.tone, ChipTone.warning);
    // Bills never block opening.
    final open = tester.widget<MadarButton>(
      find.widgetWithText(MadarButton, _en['till.open_button']!),
    );
    expect(open.enabled, isTrue);
  });

  group('one connection state', () {
    FixedTillConnection fixed(WidgetTester tester) =>
        ProviderScope.containerOf(
              tester.element(find.byType(MaterialApp)),
            ).read(tillConnectionProvider.notifier)
            as FixedTillConnection;

    testWidgets('the open-till banner follows online, offline, online', (
      tester,
    ) async {
      await _shoot(
        tester,
        overrides: [tillConnectionOverride(kOnlineConnection)],
        screen: const OpenTillScreen(),
        bridge: _FakeBridge(till: null),
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'conn-open-till-banner',
        then: (tester) async {
          final banner = _en['chrome.offline_banner']!;
          expect(find.text(banner), findsNothing);
          fixed(tester).set(kOfflineConnection);
          await tester.pump();
          expect(find.text(banner), findsOneWidget);
          fixed(tester).set(kOnlineConnection);
          await tester.pump();
          expect(find.text(banner), findsNothing);
        },
      );
    });

    for (final (connection, word) in [
      (kOnlineConnection, 'till.unconfirmed'),
      (kOfflineConnection, 'chrome.offline'),
    ]) {
      testWidgets('a figure not from the server says $word', (tester) async {
        final bridge = _FakeBridge(online: false);
        await _shoot(
          tester,
          overrides: [tillConnectionOverride(connection)],
          screen: TillScreen(onOpenOrders: () {}),
          bridge: bridge,
          size: _ipad,
          theme: MadarTheme.light(),
          name: 'conn-badge-$word',
        );
        expect(find.text(_en[word]!), findsOneWidget);
        final other = word == 'till.unconfirmed'
            ? 'chrome.offline'
            : 'till.unconfirmed';
        expect(find.text(_en[other]!), findsNothing);
      });
    }

    testWidgets('the strip words the core: a stale run it answered goes', (
      tester,
    ) async {
      final bridge = _FakeBridge(till: null, sync: _syncStale);
      final line = _en['sync.stale_offline']!.split('{')[0];
      await _shoot(
        tester,
        overrides: [
          tillConnectionOverride(
            TillConnection(
              signedIn: true,
              server: ServerReach.offline,
              sync: fakeSyncStatus(online: false),
            ),
          ),
        ],
        screen: const OpenTillScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'conn-stale-strip',
        then: (tester) async {
          expect(find.textContaining(line), findsOneWidget);
          // Back online, and a later pull answered the run: the core says
          // done, and the strip stops saying anything failed.
          bridge.sync = _syncDone;
          fixed(tester).set(
            TillConnection(
              signedIn: true,
              server: ServerReach.online,
              sync: fakeSyncStatus(),
            ),
          );
          await tester.pump();
          await tester.pump();
          expect(find.textContaining(line), findsNothing);
          expect(find.text(_en['sync.stale_error']!), findsNothing);
          expect(find.text(_en['sync.done']!), findsOneWidget);
        },
      );
    });

    // What the core says is wrong now, in plain words; Retry where a retry
    // can help.
    for (final (reason, key, retry) in [
      ('server_error', 'sync.stale_server', true),
      ('auth_expired', 'sync.stale_auth', true),
      ('throttled', 'sync.stale_throttled', true),
      ('refused', 'sync.stale_refused', false),
    ]) {
      testWidgets('a stale strip says what failed: $reason', (tester) async {
        final bridge = _FakeBridge(
          till: null,
          sync: TillOpenSyncView(
            blocked: 0,
            blockedClose: false,
            state: 'stale',
            tillId: 'sh-1',
            startedAt: '2026-09-12T15:02:00Z',
            finishedAt: '2026-09-12T15:02:09Z',
            staleReason: reason,
            changesApplied: 0,
            pendingOutbox: 0,
          ),
        );
        await _shoot(
          tester,
          overrides: [
            tillConnectionOverride(
              TillConnection(
                signedIn: true,
                server: ServerReach.online,
                dead: 2,
                sync: fakeSyncStatus(freshness: 'stale'),
              ),
            ),
          ],
          screen: const OpenTillScreen(),
          bridge: bridge,
          size: _ipad,
          theme: MadarTheme.light(),
          name: 'conn-stale-$reason',
          then: (tester) async {
            final words = _en[key]!.replaceAll(RegExp(r'\{[^}]*\}'), '').trim();
            expect(find.textContaining(words), findsOneWidget);
            expect(find.text(_en['sync.stale_error']!), findsNothing);
            expect(
              find.text(_en['sync.retry']!),
              retry ? findsOneWidget : findsNothing,
            );
          },
        );
      });
    }

    testWidgets('a reconnect reconciles the open-till form', (tester) async {
      final bridge = _FakeBridge(till: null);
      await _shoot(
        tester,
        overrides: [tillConnectionOverride(kOfflineConnection)],
        screen: const OpenTillScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'conn-reconnect',
        then: (tester) async {
          final before = bridge.refreshTills;
          fixed(tester).set(
            const TillConnection(
              signedIn: true,
              server: ServerReach.online,
              reconnects: 1,
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(bridge.refreshTills, greaterThan(before));
        },
      );
    });
  });

  for (final (view, key) in [
    (_syncRunning, 'sync.running'),
    (_syncDone, 'sync.done'),
  ]) {
    testWidgets('open_till_sync_strip_states: ${view.state}', (tester) async {
      await _shoot(
        tester,
        screen: const TillScreen(),
        bridge: _FakeBridge(till: null, sync: view),
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'flow-sync-${view.state}',
      );
      expect(find.text(_en[key]!), findsOneWidget);
    });
  }

  for (final arabic in [false, true]) {
    testWidgets('a till with no menu yet is not called up to date '
        '(${arabic ? 'ar' : 'en'})', (tester) async {
      final words = arabic ? _ar : _en;
      final bridge = _FakeBridge(
        till: null,
        sync: _syncDone,
        arabic: arabic,
        menu: const [],
      );
      await _shoot(
        tester,
        screen: const TillScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'flow-sync-no-menu${arabic ? '-ar' : ''}',
        then: (tester) async {
          expect(find.text(words['sync.done']!), findsNothing);
          expect(find.text(words['order.empty_desc']!), findsOneWidget);
          bridge.menu = [_latte];
          ProviderScope.containerOf(
            tester.element(find.byType(TillScreen)),
          ).read(catalogTickProvider.notifier).bump();
          await tester.pump();
          await tester.pump();
          expect(find.text(words['sync.done']!), findsOneWidget);
          expect(find.text(words['order.empty_desc']!), findsNothing);
        },
      );
    });
  }

  testWidgets('open_till_sync_strip_states: stale', (tester) async {
    final stale = _FakeBridge(till: null, sync: _syncStale);
    await _shoot(
      tester,
      overrides: [tillConnectionOverride(kOfflineConnection)],
      screen: const TillScreen(),
      bridge: stale,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'flow-sync-stale',
    );
    expect(
      find.textContaining(_en['sync.stale_offline']!.split('{')[0]),
      findsOneWidget,
    );
    await tapButton(tester, _en['sync.retry']!);
    expect(stale.syncNows, 1);
  });

  testWidgets('sync_strip_never_blocks_selling', (tester) async {
    final bridge = _FakeBridge(till: null, sync: _syncRunning);
    await _shoot(
      tester,
      screen: const TillScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'flow-sync-open',
    );
    expect(find.text(_en['sync.running']!), findsOneWidget);
    await tapButton(tester, _en['till.open_button']!);
    expect(bridge.opens, 1);
    // The sell header shows it too, for its first minute, and then lets go.
    final started = DateTime.parse('2026-09-12T15:02:04Z');
    expect(tillSyncShowsInHeader(_syncRunning, started), isTrue);
    expect(
      tillSyncShowsInHeader(
        _syncDone,
        started.add(const Duration(seconds: 30)),
      ),
      isTrue,
    );
    expect(
      tillSyncShowsInHeader(_syncDone, started.add(const Duration(minutes: 2))),
      isFalse,
    );
  });

  testWidgets('close_till_screen_requires_note_on_disagree', (tester) async {
    final bridge = _FakeBridge();
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: bridge,
      size: _phone,
      theme: MadarTheme.light(),
      name: 'flow-close-note',
    );
    await tester.enterText(find.byType(TextField).first, '2380');
    await tester.pump(const Duration(milliseconds: 100));
    Finder choice(String key) => find.widgetWithText(MadarButton, _en[key]!);
    // CIB does not match; InstaPay is checked.
    await tester.ensureVisible(choice('till.reconcile_disagree').first);
    await tester.pump();
    await tester.tap(choice('till.reconcile_disagree').first);
    await tester.pump(const Duration(milliseconds: 200));
    await typeInto(tester, const ValueKey('declared-CIB – counter'), '4700');
    await tester.ensureVisible(choice('till.reconcile_checked').last);
    await tester.pump();
    await tester.tap(choice('till.reconcile_checked').last);
    await tester.pump(const Duration(milliseconds: 200));
    await tapButton(tester, _en['till.close_title']!);
    expect(bridge.closes, isEmpty);
    expect(find.text(_en['till.reconcile_note_required']!), findsWidgets);
    await typeInto(
      tester,
      const ValueKey('note-CIB – counter'),
      'Machine batch cut early',
    );
    await tapButton(tester, _en['till.close_title']!);
    expect(bridge.closes, hasLength(1));
    final sent = bridge.closes.single;
    expect(sent.map((r) => r.method), ['CIB – counter', 'InstaPay']);
    expect(sent.first.status, 'disagreed');
    expect(sent.first.declaredAmountMinor, 470000);
    expect(sent.first.note, 'Machine batch cut early');
    expect(sent.last.status, 'checked');
    expect(sent.last.declaredAmountMinor, isNull);
  });

  // Release D, A1: with the rule on `hide` the close ends in "Till closed" and
  // the teller's own count, never the expected cash or the difference.
  testWidgets('close_till_hide_shows_only_the_count', (tester) async {
    final bridge = _FakeBridge(methods: [_methods.first], closeReport: 'hide');
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: bridge,
      size: _phone,
      theme: MadarTheme.light(),
      name: 'flow-close-blind',
    );
    await tester.enterText(find.byType(TextField).first, '2380');
    await tester.pump(const Duration(milliseconds: 100));
    await tapButton(tester, _en['till.close_title']!);
    expect(bridge.closes, hasLength(1));
    expect(find.text(_en['till.closed_blind_title']!), findsOneWidget);
    expect(find.text(_en['till.closed_blind_counted']!), findsOneWidget);
    expect(find.text(_en['till.closed_blind_note']!), findsOneWidget);
    // The count the teller typed, in the sheet (the form behind it shows it too).
    expect(
      find.descendant(
        of: find.byType(TillClosedSheet),
        matching: find.textContaining('2,380.00'),
      ),
      findsOneWidget,
    );
    // No Z report, no Print, and none of the words that give the figures away.
    expect(find.text(_en['till.closed_report_title']!), findsNothing);
    expect(find.text(_en['till.print_report']!), findsNothing);
    for (final key in const [
      'till.expected_cash',
      'till.difference',
      'till.system_cash',
      'till.drawer_short',
      'till.drawer_over',
    ]) {
      final word = _en[key];
      // In the sheet: the count form behind it is the teller's own screen.
      if (word != null) {
        expect(
          find.descendant(
            of: find.byType(TillClosedSheet),
            matching: find.textContaining(word),
          ),
          findsNothing,
        );
      }
    }
  });

  // What a tablet shows once the till is closed: the count alone on a blind
  // branch, the report with its drawer in view on the others.
  for (final arabic in [false, true]) {
    for (final rule in ['hide', 'show']) {
      final lang = arabic ? 'ar' : 'en';
      testWidgets('till closed on a tablet: $rule, $lang', (tester) async {
        final words = arabic ? _ar : _en;
        await _shoot(
          tester,
          screen: const CloseTillScreen(),
          bridge: _FakeBridge(
            methods: [_methods.first],
            closeReport: rule,
            arabic: arabic,
          ),
          size: _ipad,
          theme: arabic ? MadarTheme.dark() : MadarTheme.light(),
          name: 'closed-$rule-$lang',
          then: (tester) async {
            await tester.enterText(find.byType(TextField).first, '2380');
            await tester.pump(const Duration(milliseconds: 100));
            await tapButton(tester, words['till.close_title']!);
            await tester.pump(const Duration(milliseconds: 600));
            expect(
              find.text(
                words[rule == 'hide'
                    ? 'till.closed_blind_title'
                    : 'till.closed_report_title']!,
              ),
              findsOneWidget,
            );
            // The drawer is read without scrolling, not under every table.
            if (rule == 'show') {
              final drawer = find.text(words['till.opening_cash']!).last;
              expect(tester.getBottomLeft(drawer).dy, lessThan(_ipad.height));
            }
          },
        );
      });
    }
  }

  testWidgets('close_till_show_opens_the_z_report_as_before', (tester) async {
    final bridge = _FakeBridge(methods: [_methods.first]);
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: bridge,
      size: _phone,
      theme: MadarTheme.light(),
      name: 'flow-close-show',
    );
    await tester.enterText(find.byType(TextField).first, '2380');
    await tester.pump(const Duration(milliseconds: 100));
    await tapButton(tester, _en['till.close_title']!);
    expect(bridge.closes, hasLength(1));
    expect(find.text(_en['till.closed_report_title']!), findsOneWidget);
    expect(find.text(_en['till.closed_blind_title']!), findsNothing);
  });

  testWidgets('close_till_unanswered_checks_never_block', (tester) async {
    final bridge = _FakeBridge();
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: bridge,
      size: _phone,
      theme: MadarTheme.light(),
      name: 'flow-close-unanswered',
    );
    await tester.enterText(find.byType(TextField).first, '2380');
    await tester.pump(const Duration(milliseconds: 100));
    // Nothing ticked, nothing disagreed: closing still goes through, and the
    // methods are left for the core to record as not reviewed.
    await tapButton(tester, _en['till.close_title']!);
    expect(bridge.closes, hasLength(1));
    expect(bridge.closes.single, isEmpty);
  });

  testWidgets('close_till_last_till_warning_is_non_blocking', (tester) async {
    final bridge = _FakeBridge(methods: [_methods.first], lastTill: _lastTill);
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'flow-close-last',
    );
    await tester.enterText(find.byType(TextField).first, '2380');
    await tester.pump(const Duration(milliseconds: 100));
    await tapButton(tester, _en['till.close_title']!);
    expect(find.text(_en['till.last_till_title']!), findsOneWidget);
    expect(bridge.closes, isEmpty);
    await _capture(tester, 'flow-close-last-dialog');
    await tapButton(tester, _en['till.close_anyway']!);
    expect(bridge.closes, hasLength(1));
  });

  for (final (device, size) in const [
    ('phone', _phone),
    ('portrait', Size(834, 1194)),
    ('ipad', _ipad),
    ('windows', Size(1280, 800)),
  ]) {
    for (final arabic in [false, true]) {
      testWidgets('close_till_names_the_riders_out_and_never_blocks '
          '($device ${arabic ? 'ar' : 'en'})', (tester) async {
        RiderView rider(String id, String name, int out, int cash) => RiderView(
          id: id,
          name: name,
          onList: true,
          ordersOut: out,
          cashMinor: cash,
          todayOrders: 0,
          todayFeesMinor: 0,
          unsaved: false,
        );
        final words = arabic ? _ar : _en;
        final bridge = _FakeBridge(
          arabic: arabic,
          methods: [_methods.first],
          people: [
            rider('a', arabic ? 'أحمد' : 'Ahmed', 3, 64000),
            rider('o', arabic ? 'عمر' : 'Omar', 1, 12000),
            rider('k', arabic ? 'كريم' : 'Karim', 0, 0),
          ],
        );
        await _shoot(
          tester,
          screen: const CloseTillScreen(),
          bridge: bridge,
          size: size,
          theme: MadarTheme.light(),
          name: 'close-riders-$device-${arabic ? 'ar' : 'en'}',
        );
        await tester.enterText(find.byType(TextField).first, '2380');
        await tester.pump(const Duration(milliseconds: 100));
        await tapButton(tester, words['till.close_title']!);
        expect(find.byKey(const ValueKey('rider-out:a')), findsOneWidget);
        expect(find.byKey(const ValueKey('rider-out:k')), findsNothing);
        if (!arabic) {
          expect(
            find.text('Ahmed still has 3 orders, EGP 640.00'),
            findsOneWidget,
          );
        }
        await _capture(
          tester,
          'close-riders-$device-${arabic ? 'ar' : 'en'}-dialog',
        );
        await tapButton(tester, words['till.held_open_back']!);
        expect(bridge.closes, isEmpty);
        await tapButton(tester, words['till.close_title']!);
        await tapButton(tester, words['till.held_open_continue']!);
        expect(bridge.closes, hasLength(1));
      });
    }
  }

  testWidgets('close_till_warns_about_held_orders_first', (tester) async {
    final bridge = _FakeBridge(
      methods: [_methods.first],
      preflight: ClosePreflightView(
        heldCount: 1,
        heldTotalMinor: 8000,
        held: const [
          HeldLeftOpenView(
            id: 'h-1',
            label: 'Omar',
            startedByName: 'Ali',
            itemCount: 2,
            totalMinor: 8000,
            inHand: false,
          ),
        ],
        title: _en['till.held_open_title']!.replaceAll('{count}', '1'),
        body: _en['till.held_open_body']!,
      ),
    );
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'flow-close-held',
    );
    await tester.enterText(find.byType(TextField).first, '2380');
    await tester.pump(const Duration(milliseconds: 100));

    // Go back: nothing closes.
    await tapButton(tester, _en['till.close_title']!);
    expect(find.text('Omar'), findsOneWidget);
    expect(find.text('Started by Ali'), findsOneWidget);
    await _capture(tester, 'flow-close-held-sheet');
    await tapButton(tester, _en['till.held_open_back']!);
    expect(bridge.closes, isEmpty);

    // Close anyway: the close says so.
    await tapButton(tester, _en['till.close_title']!);
    await tapButton(tester, _en['till.held_open_continue']!);
    expect(bridge.closes, hasLength(1));
    expect(bridge.leftHeldOpen, [true]);
  });

  // The field report: seven held orders on a landscape iPad 9th gen pushed
  // "Close anyway" off the sheet and the till could not be closed. The list
  // scrolls; the buttons stay reachable however many there are.
  testWidgets('close_till_with_many_held_orders_keeps_close_anyway_reachable', (
    tester,
  ) async {
    const n = 12;
    final bridge = _FakeBridge(
      methods: [_methods.first],
      preflight: ClosePreflightView(
        heldCount: n,
        heldTotalMinor: n * 13000,
        held: [
          for (var i = 0; i < n; i++)
            HeldLeftOpenView(
              id: 'h-$i',
              label: 'Order $i',
              startedByName: 'Sayed',
              itemCount: 1,
              totalMinor: 13000,
              inHand: false,
            ),
        ],
        title: _en['till.held_open_title']!.replaceAll('{count}', '$n'),
        body: _en['till.held_open_body']!,
      ),
    );
    await _shoot(
      tester,
      screen: const CloseTillScreen(),
      bridge: bridge,
      size: const Size(1080, 810),
      theme: MadarTheme.light(),
      name: 'flow-close-held-many',
    );
    await tester.enterText(find.byType(TextField).first, '2380');
    await tester.pump(const Duration(milliseconds: 100));
    await tapButton(tester, _en['till.close_title']!);
    expect(tester.takeException(), isNull, reason: 'no overflow');
    await _capture(tester, 'flow-close-held-many-sheet');

    // The last order is there, by scrolling the list.
    await tester.dragUntilVisible(
      find.text('Order ${n - 1}'),
      find.byKey(const ValueKey('held-close-list')),
      const Offset(0, -200),
    );
    expect(find.text('Order ${n - 1}'), findsOneWidget);

    await tapButton(tester, _en['till.held_open_continue']!);
    expect(bridge.closes, hasLength(1));
    expect(bridge.leftHeldOpen, [true]);
  });
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!_render) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/render')..createSync(recursive: true);
    File(
      '${dir.path}/till-$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}
