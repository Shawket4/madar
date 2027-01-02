// Renders Orders to PNG so it can be LOOKED at.
//
// Orders is where a teller finds a sale to reprint or correct, and a row
// whose figures sit wrong is a row that gets misread. There is no simulator
// here; `MADAR_RENDER=true` writes `build/render/orders-*.png` — the iPad
// list with the sale beside it, the same in the dark under All, All when
// offline, the ⋯ and void sheets, and the phone in Arabic (list and sale),
// mirrored. Without the flag it still builds every board and fails on any
// layout exception, which is the part CI cares about.
//
// The words in here are fixture text so the pictures read like the app;
// the app's own words come through `bridge.tr`, with the redesign's new
// keys falling back to `historyFallbackStrings` until the core learns them.

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:design_system/design_system.dart';
import 'package:feature_checkout/feature_checkout.dart'
    show MoneyGoesBack, ReceiptPaper, SplitAllocator;
import 'package:feature_history/feature_history.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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

OrderSummaryView _order(
  int n, {
  required String at,
  int total = 19600,
  String payment = 'Cash',
  String status = 'completed',
  bool queued = false,
  bool flagged = false,
  String type = 'dine_in',
  String? customer,
  String? ref,
  String display = '',
  int? voided,
  int? backed,
}) => OrderSummaryView(
  id: queued ? 'local-$n' : 'o-$n',
  orderNumber: queued ? null : n,
  subtotalMinor: total * 100 ~/ 114,
  taxMinor: total - total * 100 ~/ 114,
  totalMinor: total,
  paymentLabel: payment,
  status: status,
  createdAt: at,
  queued: queued,
  tellerName: queued ? null : 'Sara',
  priceFlagged: flagged,
  displayNumber: display,
  orderType: type,
  customerName: customer,
  orderRef: ref,
  voidedMinor: voided,
  refundedMinor: backed,
);

/// This till, newest first, the way the mirror hands them back.
final _tillOrders = <OrderSummaryView>[
  // A queued sale is a counter sale by construction, and the core says so.
  _order(
    1043,
    at: '2026-09-12T19:40:00Z',
    total: 4500,
    queued: true,
    type: 'takeaway',
  ),
  _order(1042, at: '2026-09-12T19:31:00Z', customer: 'Omar'),
  // Rung while this till was offline, against a menu that has since moved.
  _order(
    1041,
    at: '2026-09-12T19:28:00Z',
    total: 4500,
    payment: 'Card',
    type: 'takeaway',
    flagged: true,
  ),
  _order(
    1040,
    at: '2026-09-12T19:20:00Z',
    total: 21000,
    type: 'delivery',
    ref: '#D-118',
  ),
  _order(1039, at: '2026-09-12T19:12:00Z', total: 6000, status: 'voided'),
  _order(1038, at: '2026-09-12T19:05:00Z', total: 31000, payment: 'Card'),
  _order(1037, at: '2026-09-12T18:58:00Z', total: 8500, payment: 'Wallet'),
  _order(1036, at: '2026-09-12T18:51:00Z', total: 12000),
  _order(1035, at: '2026-09-12T18:44:00Z', total: 3500),
  _order(1034, at: '2026-09-12T18:30:00Z', total: 9000, payment: 'Card'),
  _order(1033, at: '2026-09-12T18:12:00Z', total: 15500),
  _order(1032, at: '2026-09-12T17:58:00Z', total: 27000, payment: 'Card'),
];

/// Yesterday's page under All.
final _pastOrders = <OrderSummaryView>[
  for (var i = 0; i < 12; i++)
    _order(
      990 - i,
      at: '2026-09-11T${(20 - i).toString().padLeft(2, '0')}:14:00Z',
      total: 4500 + i * 1700,
      payment: i.isEven ? 'Cash' : 'Card',
      status: i == 4 ? 'voided' : 'completed',
    ),
];

/// The one sale in the fixture that has money already given back on it.
const _partlyRefundedOrderId = 'o-1042';

const _detail1042 = OrderDetailView(
  id: 'o-1042',
  orderNumber: 1042,
  status: 'completed',
  paymentLabel: 'Cash',
  subtotalMinor: 17500,
  grossSubtotalMinor: 17500,
  discountMinor: 0,
  taxMinor: 2407,
  totalMinor: 19600,
  createdAt: '2026-09-12T19:31:00Z',
  deals: [],
  lines: [
    OrderDetailLineView(
      kind: 'item',
      name: 'Latte',
      qty: 2,
      sizeLabel: 'Large',
      lineTotalMinor: 9000,
      addons: [ReceiptModifierView(name: 'Oat milk', priceMinor: 0)],
      optionals: [],
    ),
    OrderDetailLineView(
      kind: 'item',
      name: 'Espresso',
      qty: 1,
      lineTotalMinor: 3500,
      addons: [],
      optionals: [],
    ),
    OrderDetailLineView(
      kind: 'item',
      name: 'Flat white',
      qty: 1,
      lineTotalMinor: 5000,
      addons: [],
      optionals: [],
    ),
  ],
);

const _receipt1042 = ReceiptView(
  deals: [],
  localOrderId: 'o-1042',
  orderNumber: 1042,
  isVoided: false,
  lines: [],
  paymentLabel: 'Cash',
  subtotalMinor: 17500,
  discountMinor: 0,
  taxMinor: 2407,
  serviceChargeMinor: 2100,
  deliveryFeeMinor: 0,
  totalMinor: 19600,
  tipMinor: 0,
  amountTenderedMinor: 20000,
  changeMinor: 400,
  isCash: true,
  tellerName: 'Sara',
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-09-12T19:31:00Z',
  payments: [],
  displayNumber: '',
  serviceChargeWaivedMinor: 0,
  taxInclusive: false,
  taxRate: 0.14,
);

/// T2's bill (B5, B6) as the core hands it over in each language: a combo
/// whose Latte took oat milk, then two pastries under a deal. Each part's row
/// is what it adds (its add-ons with it) and the pastries sit at their normal
/// prices; the deal comes off under the gross subtotal, as on the receipt.
OrderDetailView _dealComboDetail({required bool arabic}) => OrderDetailView(
  id: 'o-1044',
  orderNumber: 1044,
  status: 'completed',
  paymentLabel: 'Cash',
  subtotalMinor: 90000,
  grossSubtotalMinor: 95000,
  discountMinor: 0,
  taxMinor: 11053,
  totalMinor: 90000,
  createdAt: '2026-09-12T19:45:00Z',
  deals: [
    ReceiptDealView(
      name: arabic ? 'أي قطعتين معجنات بـ ٢٥٠' : 'Any 2 pastries for 250',
      discountMinor: 5000,
    ),
  ],
  lines: [
    OrderDetailLineView(
      kind: 'combo',
      name: arabic ? 'قهوة وحلوى' : 'Coffee & Treat',
      qty: 2,
      lineTotalMinor: 65000,
      addons: const [],
      optionals: const [],
    ),
    OrderDetailLineView(
      kind: 'combo_part',
      name: arabic ? 'لاتيه' : 'Latte',
      qty: 2,
      lineTotalMinor: 22880,
      addons: [
        ReceiptModifierView(
          name: arabic ? 'حليب الشوفان' : 'Oat Milk',
          priceMinor: 8000,
        ),
      ],
      optionals: const [],
    ),
    OrderDetailLineView(
      kind: 'combo_part',
      name: arabic ? 'فانيليا سوفت سيرف' : 'Vanilla Soft Serve',
      qty: 2,
      sizeLabel: 'large',
      lineTotalMinor: 16692,
      addons: const [],
      optionals: const [],
    ),
    OrderDetailLineView(
      kind: 'combo_part',
      name: arabic ? 'كوكيز' : 'Cookies',
      qty: 2,
      lineTotalMinor: 25428,
      addons: const [],
      optionals: const [],
    ),
    OrderDetailLineView(
      kind: 'item',
      name: arabic ? 'براونيز' : 'Brownies',
      qty: 1,
      lineTotalMinor: 12000,
      addons: const [],
      optionals: const [],
    ),
    OrderDetailLineView(
      kind: 'item',
      name: arabic ? 'كوكيز' : 'Cookies',
      qty: 1,
      lineTotalMinor: 18000,
      addons: const [],
      optionals: const [],
    ),
  ],
);

/// That sale's receipt: VAT inside the prices, no service, no tip.
const _receiptDealCombo = ReceiptView(
  deals: [],
  localOrderId: 'o-1044',
  orderNumber: 1044,
  isVoided: false,
  lines: [],
  paymentLabel: 'Cash',
  subtotalMinor: 90000,
  discountMinor: 0,
  taxMinor: 11053,
  serviceChargeMinor: 0,
  deliveryFeeMinor: 0,
  totalMinor: 90000,
  tipMinor: 0,
  amountTenderedMinor: 90000,
  changeMinor: 0,
  isCash: true,
  tellerName: 'Sara',
  isDelivery: false,
  queuedOffline: false,
  createdAt: '2026-09-12T19:45:00Z',
  payments: [],
  displayNumber: '',
  serviceChargeWaivedMinor: 0,
  taxInclusive: true,
  taxRate: 0.14,
);

const _mona = CustomerView(
  id: 'c-mona',
  name: 'Mona Adel',
  phoneHint: '•••• 4567',
  loyaltyCustomerId: 'c-mona',
  pending: false,
  isMember: true,
  balanceLabel: '120 points',
);

/// A bridge that answers what Orders asks, from fixtures. [online] false is
/// a till with no network; [arabic] mirrors the screen.
class _FakeBridge implements MadarBridge {
  _FakeBridge({
    this.online = true,
    this.arabic = false,
    this.fullyRefunded = false,
    this.refunded = true,
    this.blind = false,
    this.refundLines = false,
    this.receiptKept = true,
  });

  final bool online;

  /// Off, the queued sale is a table's bill paid offline: the till printed no
  /// receipt of its own for it, so none can be read until it is sent.
  final bool receiptKept;

  /// `refundableLines` answers one Latte line (two units, EGP 65.00 each);
  /// off, the sheet reads no lines (a money-only refund).
  final bool refundLines;

  /// The lines [refundLines] answers with, and what has gone back of sale 1042
  /// by now when another till gave some back meanwhile.
  List<RefundableLineView> refundable = const [
    RefundableLineView(
      orderItemId: 'li-latte',
      name: 'Latte',
      soldQty: 2,
      refundableQty: 2,
      unitShareMinor: 6500,
    ),
  ];
  int? refundedNow;
  bool refundsFail = false;

  /// The signed-in person does not hold `till.cash_spot_check`.
  final bool blind;
  final bool arabic;

  /// The one sale with refunds on it has had ALL of its money given back.
  bool fullyRefunded;

  /// Whether that sale has any refund at all (a sale with one cannot be
  /// voided, so the void sheet is shown on one without).
  bool refunded;

  /// Who each sale is for, as the core's `orderCustomer` answers it: what
  /// `attachCustomer` last wrote for that sale, by the id the screen passed.
  final Map<String, CustomerView> orderCustomers = {};

  /// Every `attachCustomer` call, in order: (order id, customer id or null).
  final List<(String, String?)> attaches = [];

  /// This till's rows as the local store holds them now.
  List<OrderSummaryView> tillOrders = _tillOrders;

  /// Every till's rows, as the server's search answers.
  List<OrderSummaryView> pastOrders = _pastOrders;

  /// What `orderDetail` / `orderReceiptView` answer for the open sale.
  OrderDetailView detail = _detail1042;
  ReceiptView receipt = _receipt1042;

  /// The answer on earlier refunds waits for this one (its error is a read
  /// that failed).
  Completer<void>? refundsAnswer;

  /// Manual syncs asked for (a person's pull), and what landing one does to
  /// the local rows.
  int syncs = 0;
  void Function()? onSync;

  /// What the voided sale 1039 still holds.
  int stillHeld = 0;

  /// Two tills were paid for the sale's bill (a shop with a main device).
  List<HubPaymentView> payments = const [];
  String? warning;
  final List<String> plannedFor = [];
  final List<Map<Symbol, dynamic>> refundsAsked = [];

  /// Sale 1042 as the core tells it: three lattes and a cake, paid in cash.
  late final money = FakeMoneyBack(
    arabic: arabic,
    lines: const [
      (
        VoidableLineView(
          orderItemId: 'li-latte',
          name: 'Latte',
          soldQty: 2,
          leftQty: 2,
        ),
        6500,
      ),
      (
        VoidableLineView(
          orderItemId: 'li-cake',
          name: 'Cake',
          soldQty: 1,
          leftQty: 1,
        ),
        11000,
      ),
    ],
    totalMinor: 24000,
    paid: const [MoneyLeg(method: 'cash', amountMinor: 24000)],
  );

  /// Another till was allowed to void the sale and never said it did: what the
  /// person is asked, until they answered. And what was asked of the core.
  String? unconfirmed;
  late final bool voidAsked = unconfirmed != null;
  final List<String> voids = [];

  /// Whole voids sent the way they always were.
  final List<String> wholeVoids = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #tillFiguresVisible) return !blind;
    if (payments.isNotEmpty) {
      switch (invocation.memberName) {
        case #hubStatus:
          return const HubStatusView(
            isOn: true,
            here: false,
            ready: true,
            problem: '',
          );
        case #hubPayments:
          return payments;
        case #hubSaleWarning:
          return warning;
        case #refundMethodPlan:
          plannedFor.add(
            invocation.namedArguments[#orderPaymentMethod] as String,
          );
        case #decideOrderAct:
          return const ActDecisionView(outcome: 'allow', reason: '');
      }
    }
    if (invocation.memberName == #decideOrderAct) {
      return const ActDecisionView(outcome: 'allow', reason: '');
    }
    if (invocation.memberName == #hubVoidAnyway) {
      voids.add('back: ${invocation.namedArguments[#moneyBack]}');
      unconfirmed = null;
      return null;
    }
    if (invocation.memberName == #voidOrderApproved) {
      wholeVoids.add(invocation.namedArguments[#reason] as String);
      return Future<void>.value();
    }
    if (invocation.memberName == #voidLines && !voidAsked) {
      return money.answer(invocation);
    }
    if (invocation.memberName == #voidLines) {
      money.answer(invocation);
      voids.add('void ${invocation.namedArguments[#reason]}');
      return unconfirmed == null
          ? Future<void>.value()
          : Future<void>.error(
              MadarError.forbidden(
                resource: 'HUB_VOID_UNCONFIRMED',
                action: unconfirmed!,
              ),
            );
    }
    if (invocation.memberName == #refundBy) {
      refundsAsked.add(invocation.namedArguments);
    }
    final back = money.answer(invocation);
    if (back != FakeMoneyBack.unasked) return back;
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final name = invocation.memberName;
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
    if (name == #refundableLines && refundLines) {
      return Future<List<RefundableLineView>>.value(refundable);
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
    if (name == #trCount) {
      final a = invocation.namedArguments;
      return coreWordCount(a[#key] as String, a[#n] as int, arabic: arabic);
    }
    if (name == #tr) {
      final key = invocation.namedArguments[#key] as String? ?? '';
      // Unknown keys come back as the key, exactly like the core. No
      // English fallback in the Arabic run: falling back is how a missing
      // Arabic string renders as English and goes unnoticed, which is the
      // bug these pictures exist to catch.
      return (arabic ? _ar[key] : _en[key]) ?? key;
    }
    if (name == #locale) return arabic ? 'ar' : 'en';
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
      return MadarFormat.stamp(at, DateTime(at.year, 9, 12), locale: lang);
    }
    if (name == #isRtl) return arabic;
    if (name == #appRoute) return AppRoute.order;
    if (name == #currentSession) {
      return SessionSnapshot(
        userId: 'u-1',
        displayName: 'Sara',
        role: 'teller',
        currencyCode: 'EGP',
        taxRate: 0.14,
        taxInclusive: true,
        serviceChargeRate: 0.12,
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
      return switch (style) {
        TimeStyle.time => hm,
        TimeStyle.dateShort => 'Sep ${at.day}',
        _ => 'Sep ${at.day} · $hm',
      };
    }
    if (name == #humanMessage) return 'Something went wrong';
    if (name == #listOrderRefunds) {
      final id = invocation.namedArguments[#orderId] as String? ?? '';
      // One sale carries a part refund; everything else is untouched, so the
      // panel shows the block on exactly one row.
      final refunded = id != _partlyRefundedOrderId || !this.refunded
          ? 0
          : fullyRefunded
          ? 24000
          : refundedNow ?? 5000;
      if (refundsFail) {
        return Future<OrderRefundsView>.error(
          const MadarError.offline(detail: 'x'),
        );
      }
      return (refundsAnswer?.future ?? Future<void>.value()).then(
        (_) => OrderRefundsView(
          orderId: id,
          orderStatus: 'completed',
          totalMinor: 24000,
          refundedMinor: refunded,
          refundedCashMinor: refunded,
          refundableRemainingMinor: 24000 - refunded,
          stillHeldMinor: id == 'o-1039' ? stillHeld : 0,
          refunds: refunded == 0
              ? const []
              : [
                  RefundView(
                    id: 'rf-1',
                    orderId: _partlyRefundedOrderId,
                    amountMinor: refunded,
                    method: 'Cash',
                    isCash: true,
                    reason: 'quality_issue',
                    issuedAt: '2026-09-12T19:40:00Z',
                    issuedByName: 'Sara',
                    lines: const [],
                    queued: false,
                    kind: 'refund',
                    tipMinor: 0,
                  ),
                ],
        ),
      );
    }
    if (name == #loyaltySettings) {
      // The branch runs a points programme, so *Add points* is offered.
      return Future<LoyaltyProgrammeView>.value(
        const LoyaltyProgrammeView(
          enabled: true,
          mode: 'points',
          programName: 'Corner Rewards',
          balanceLabel: 'points',
        ),
      );
    }
    if (name == #loyaltyAwardWindowOpen) {
      final at = invocation.namedArguments[#orderCreatedAt] as String;
      // The fixture clock is 12 Sep 2026, 20:00 — this till is inside the
      // window, yesterday's sales are not.
      return DateTime.parse(at).isAfter(DateTime.utc(2026, 9, 11, 20));
    }
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) return _till;
    if (name == #currentTill || name == #refreshTill) {
      return Future<TillView?>.value(_till);
    }
    if (name == #listTillOrders) {
      return Future<List<OrderSummaryView>>.value(tillOrders);
    }
    if (name == #syncNow) {
      syncs++;
      onSync?.call();
      return Future<SyncStatusView>.value(syncStatus());
    }
    if (name == #tillStatsChecked && blind) {
      return Future<TillStatsView>.error(
        const MadarError.forbidden(resource: 'till', action: 'spot.blind'),
      );
    }
    if (name == #tillStats || name == #tillStatsChecked) {
      return Future<TillStatsView>.value(
        const TillStatsView(salesMinor: 623000, orderCount: 42),
      );
    }
    if (name == #syncStatus) {
      return SyncStatusView(
        repairedTypes: const [],
        catalogFreshness: const FreshnessView(state: 'fresh'),
        blockedClose: false,
        pendingOutbox: online ? 0 : 1,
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
    if (name == #searchOrders) {
      final page = invocation.namedArguments[#page] as int;
      final status = invocation.namedArguments[#status] as String?;
      final rows = status == 'voided'
          ? pastOrders.where((o) => o.status == 'voided').toList()
          : pastOrders;
      return Future<OrderSearchPage>.value(
        OrderSearchPage(
          orders: page == 1 ? rows : const [],
          page: page,
          total: 318,
          hasMore: page == 1,
        ),
      );
    }
    if (name == #orderDetail) {
      // A sale's LINES come from the server; with no network there are none.
      if (!online) {
        return Future<OrderDetailView>.error(
          const MadarError.offline(detail: 'no route'),
        );
      }
      return Future<OrderDetailView>.value(detail);
    }
    if (name == #listOrderRefunds) {
      if (!online) {
        return Future<OrderRefundsView>.error(
          const MadarError.offline(detail: 'no route'),
        );
      }
    }
    // What the receipt sheet draws around the lines.
    if (name == #receiptFooter) return 'Thank you!';
    if (name == #orderReceiptView) {
      if (!receiptKept) {
        return Future<ReceiptView>.error(
          const MadarError.offline(detail: 'no route'),
        );
      }
      // The RECEIPT is a local read: the core keeps the one it printed on the
      // sale's own ledger row, so it answers with no network at all.
      return Future<ReceiptView>.value(receipt);
    }
    if (name == #refreshConnectivity) return Future<bool>.value(online);
    if (name == #pendingOutboxCount) return Future<int>.value(0);
    if (name == #orderCustomer) {
      return orderCustomers[invocation.namedArguments[#orderId] as String];
    }
    if (name == #searchCustomers) return const [_mona];
    if (name == #attachCustomer) {
      final id = invocation.namedArguments[#orderId] as String;
      final customer = invocation.namedArguments[#customerId] as String?;
      attaches.add((id, customer));
      if (customer == null) {
        orderCustomers.remove(id);
      } else {
        orderCustomers[id] = _mona;
      }
      return true; // still queued
    }
    return fakeConnectionInvocation(invocation);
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
        overrides: [
          bridgeProvider.overrideWithValue(bridge),
          // Orders reads the one connection state; the fake's reach says
          // which one this till has.
          tillConnectionOverride(
            bridge.online ? kOnlineConnection : kOfflineConnection,
          ),
        ],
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
  // The notifier loads on a microtask and the skeletons animate, so this is
  // a few frames rather than a pumpAndSettle.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
  if (then != null) await then(tester);
  expect(tester.takeException(), isNull, reason: '$name laid out cleanly');
  await _capture(tester, name);
}

/// Writes the current frame to `build/render/orders-<name>.png` when
/// rendering.
Future<void> _capture(WidgetTester tester, String name) async {
  if (!_render) return;
  final boundary =
      tester.renderObject(find.byKey(const ValueKey('shot')))
          as RenderRepaintBoundary;
  // `toImage` completes on the real event loop; inside the binding's fake
  // async zone a later `pump` can wedge behind it. `runAsync` is the door.
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final dir = Directory('build/render')..createSync(recursive: true);
    File(
      '${dir.path}/orders-$name.png',
    ).writeAsBytesSync(bytes!.buffer.asUint8List());
  });
}

/// A figure's text, with or without its LTR isolate — a table sets mono
/// cells as isolated figures.
Finder _ref(String text) => find.byWidgetPredicate(
  (w) =>
      w is Text &&
      (w.data ?? '').replaceAll('\u2066', '').replaceAll('\u2069', '') == text,
);

/// Taps the row for order [number] and lets the detail land.
Future<void> _open(WidgetTester tester, int number) async {
  await tester.tap(_ref('#$number'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
}

/// Loads the design system's Plex faces so the boards render real type —
/// without them the test binding's block font hides everything the picture
/// is for. The family name carries the package prefix because the styles do.
Future<void> _frames(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 600));
  await t.pump(const Duration(milliseconds: 600));
}

/// The window of [room]: its size, its text and its keyboard.
void _roomOf(
  WidgetTester t,
  ({String name, double width, double height, double keyboard, double text})
  room,
) {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = Size(room.width, room.height)
    ..viewInsets = FakeViewPadding(bottom: room.keyboard);
  t.platformDispatcher.textScaleFactorTestValue = room.text;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Why the last press did nothing.
final Finder _refusal = find.byWidgetPredicate(
  (w) => w is NoticeBanner && w.tone == ChipTone.danger,
);

/// The refusal is read without scrolling: whole on the screen, above the
/// keyboard, with nothing over it.
void _saidInView(WidgetTester t, String when) {
  expect(_refusal, findsOneWidget, reason: when);
  final at = t.getRect(_refusal);
  final view = t.view;
  final bottom =
      (view.physicalSize.height - view.viewInsets.bottom) /
      view.devicePixelRatio;
  expect(at.top, greaterThanOrEqualTo(0), reason: when);
  expect(at.bottom, lessThanOrEqualTo(bottom), reason: when);
  for (final y in [-0.9, 0.9]) {
    expect(
      _refusal.hitTestable(at: Alignment(0, y)),
      findsOneWidget,
      reason: '$when, $at',
    );
  }
}

/// Nothing of the sheet runs over its edge.
void _fits(WidgetTester t) {
  final all = find.descendant(
    of: find.byType(MadarEnterKey),
    matching: find.byWidgetPredicate((w) => w is Flex),
  );
  expect(all, findsWidgets);
  for (final flex in t.renderObjectList<RenderFlex>(all)) {
    expect(flex.toStringShort(), isNot(contains('OVERFLOWING')));
  }
}

/// Every word on a button of the open sheet is there whole.
void _uncut(WidgetTester t) {
  final words = find.descendant(
    of: find.descendant(
      of: find.byType(MadarEnterKey),
      matching: find.byType(MadarButton),
    ),
    matching: find.byType(RichText),
  );
  expect(words, findsWidgets);
  for (final p in t.renderObjectList<RenderParagraph>(words)) {
    final said = p.text.toPlainText();
    expect(p.didExceedMaxLines, isFalse, reason: said);
    expect(
      p.size.width + 1,
      greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity)),
      reason: said,
    );
  }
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

/// The whole note field stands over what the sheet says and its buttons.
void _noteInView(WidgetTester t) {
  final field = find.byWidgetPredicate(
    (w) => w is MadarField && w.kind == MadarFieldKind.note,
  );
  expect(
    t.getBottomLeft(field).dy,
    lessThanOrEqualTo(t.getTopLeft(find.byType(MadarRefusal)).dy),
  );
  expect(t.getTopLeft(field).dy, greaterThan(0));
}

/// The note field of a void or a refund: optional, until "Other" is picked.
void _noteSays(Map<String, String> w, {required bool optional}) {
  final plain = w == _ar ? 'ملاحظة' : 'Note';
  final said = w == _ar ? 'ملاحظة (اختياري)' : 'Note (optional)';
  expect(find.text(said), optional ? findsOneWidget : findsNothing);
  expect(find.text(plain), optional ? findsNothing : findsOneWidget);
}

void main() {
  setUpAll(() async {
    _loadWords();
    await _loadFonts();
  });

  // The widened `till.cash_spot_check` (owner, 2026-09-19): the header's
  // shift aggregate is a till money figure and goes. NOTHING else on this
  // screen does — the list, each sale's own total, its items, payments,
  // receipt preview and reprint all stay.
  testWidgets('blind: the header drops the shift aggregate, the sales stay', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(blind: true),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-blind',
      then: (t) => _open(t, 1042),
    );
    expect(find.text('This till · Blind count'), findsOneWidget);
    expect(
      find.textContaining('sales ·'),
      findsNothing,
      reason: 'no shift sales total, no order count',
    );
    expect(find.text('EGP 6,230.00'), findsNothing);
    // Everything else is untouched.
    expect(_ref('#1042'), findsWidgets);
    expect(find.text('Queued'), findsOneWidget);
    expect(find.widgetWithText(MadarStatusPill, 'Voided'), findsOneWidget);
    expect(find.textContaining('Latte'), findsOneWidget);
    expect(find.text('Reprint'), findsOneWidget);
    expect(find.text('EGP 190.00'), findsWidgets, reason: "the sale's own");
  });

  // Pull to refresh: the manual sync, then this till re-read, so a sale the
  // server had and this list did not shows without waiting for a tick.
  for (final (tag, size) in [('phone', _phone), ('ipad', _ipad)]) {
    testWidgets('a pull ($tag) syncs and shows the new sale', (tester) async {
      final bridge = _FakeBridge()
        ..tillOrders = _tillOrders.where((o) => o.id != 'o-1042').toList();
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: size,
        theme: MadarTheme.light(),
        name: 'pull-$tag',
      );
      expect(_ref('#1042'), findsNothing);
      bridge.onSync = () => bridge.tillOrders = _tillOrders;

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

      expect(bridge.syncs, 1, reason: 'one manual sync per pull');
      expect(_ref('#1042'), findsWidgets, reason: 'the new sale shows');
    });
  }

  // B5 + B6 (T2): the sale's rows add up, as its receipt does. The deal is
  // its own row under the gross subtotal, and a combo part's row carries its
  // add-on, priced, so the parts come to the combo.
  for (final arabic in [false, true]) {
    final lang = arabic ? 'AR' : 'EN';
    testWidgets('a sale with a deal and a combo add-on adds up ($lang)', (
      tester,
    ) async {
      final bridge = _FakeBridge(arabic: arabic)
        ..tillOrders = [
          _order(1044, at: '2026-09-12T19:45:00Z', total: 90000),
          ..._tillOrders,
        ]
        ..detail = _dealComboDetail(arabic: arabic)
        ..receipt = _receiptDealCombo;
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'ipad-deal-combo-${lang.toLowerCase()}',
        then: (t) async {
          await _open(t, 1044);
          // Down to the totals, so the board shows the deal row.
          await t.drag(
            find.descendant(
              of: find.byType(SalePanel),
              matching: find.byType(SingleChildScrollView),
            ),
            const Offset(0, -500),
          );
          await t.pump(const Duration(milliseconds: 400));
        },
      );
      final panel = find.byType(SalePanel);
      String plain(String s) =>
          s.replaceAll('\u2066', '').replaceAll('\u2069', '');
      Finder inPanel(Finder f) => find.descendant(of: panel, matching: f);
      final rows = tester
          .widgetList<MadarListRow>(inPanel(find.byType(MadarListRow)))
          .where((r) => r.minor != null)
          .toList();
      final sums = {
        for (final l in tester.widgetList<MadarSummaryLine>(
          inPanel(find.byType(MadarSummaryLine)),
        ))
          l.label: l.minor,
      };
      final deal = arabic
          ? 'أي قطعتين معجنات بـ ٢٥٠'
          : 'Any 2 pastries for 250';
      final words = arabic ? _ar : _en;
      final subtotal = words['order.subtotal']!;
      final total = words['order.total']!;

      // The rows: the combo, its three parts, the two pastries.
      expect(rows.map((r) => r.minor), [
        65000,
        22880,
        16692,
        25428,
        12000,
        18000,
      ]);
      // B6: the parts come to the combo, and the oat milk says what it cost.
      expect(rows[1].minor! + rows[2].minor! + rows[3].minor!, rows[0].minor);
      final oat = arabic ? 'حليب الشوفان +80.00 ج.م' : 'Oat Milk +EGP 80.00';
      expect(plain(rows[1].meta ?? ''), oat);
      expect(
        find.byWidgetPredicate((w) => w is Text && plain(w.data ?? '') == oat),
        findsOneWidget,
      );
      // B5: the lines are the subtotal, the deal comes off under it, and
      // what is left is the total.
      expect(sums[subtotal], rows[0].minor! + rows[4].minor! + rows[5].minor!);
      expect(sums[deal], -5000, reason: 'the deal is its own row');
      expect(sums[subtotal]! + sums[deal]!, sums[total]);
      expect(sums[total], 90000);
      expect(
        find.descendant(
          of: find.byKey(ValueKey('sale-deal-$deal')),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Text &&
                plain(w.data ?? '') ==
                    (arabic ? '\u221250.00 ج.م' : '\u2212EGP 50.00'),
          ),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets('the iPad: this shift beside the selected sale', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad',
      then: (t) => _open(t, 1042),
    );
    // The header counts the till in the core's words and figures.
    expect(
      find.text('This till · \u206642\u2069 sales · EGP 6,230.00'),
      findsOneWidget,
    );
    // The list: a queued sale carries no number, a voided one is tagged.
    expect(_ref('#1043'), findsNothing);
    expect(find.text('Queued'), findsOneWidget);
    expect(find.widgetWithText(MadarStatusPill, 'Voided'), findsOneWidget);
    // The sale beside it: lines, service from the receipt, VAT under the
    // total because THIS SALE's figures are inclusive — no rate: today's
    // branch rate is not what an old sale paid.
    expect(find.textContaining('Latte'), findsOneWidget);
    expect(find.text('Large · Oat milk'), findsOneWidget);
    expect(find.text('Service'), findsOneWidget);
    expect(find.text('VAT included'), findsOneWidget);
    expect(find.text('Reprint'), findsOneWidget);
    expect(find.text('Add points'), findsOneWidget);
    // What has already gone back on this sale, before anything is offered
    // about giving back more.
    // A sale rung offline against an older menu says so — on the row, and on
    // the sale with the sentence explaining what it means.
    expect(find.text('Offline price'), findsWidgets);
    expect(find.text('Refunded'), findsOneWidget);
    expect(find.text('\u2212EGP 50.00'), findsOneWidget);
    expect(find.text('Left to refund'), findsOneWidget);
    expect(find.text('EGP 190.00'), findsWidgets);
    // Void and Refund are buttons on the sale, not behind a ⋯ tile.
    expect(find.widgetWithText(MadarButton, 'Void sale'), findsOneWidget);
    expect(find.widgetWithText(MadarButton, 'Refund'), findsOneWidget);
  });

  // Owner, 2026-12-05: on a 1024 x 768 Windows till a tapped sale was
  // pushed as a page: the pane was a fixed 560 and needed a 1016-wide page.
  // It narrows to fit beside the table now; an iPad in portrait still pushes.
  for (final (tag, size, splits) in [
    ('windows-1024', const Size(1024, 768), true),
    // The page a 1024-wide till really gives Orders: the window less the rail.
    ('windows-1024-page', const Size(936, 768), true),
    ('windows-1366', const Size(1366, 768), true),
    ('ipad-portrait', const Size(834, 1194), false),
  ]) {
    testWidgets('a sale opens beside the table where both fit ($tag)', (
      tester,
    ) async {
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: _FakeBridge(),
        size: size,
        theme: MadarTheme.light(),
        name: 'split-$tag',
        then: (t) async {
          await _open(t, 1042);
          await t.pump(const Duration(milliseconds: 400));
        },
      );
      expect(find.byType(SaleScreen), splits ? findsNothing : findsOneWidget);
      expect(find.byType(SalePanel), findsOneWidget);
      if (splits) {
        // The table stays beside it, and the pane is never under a phone's.
        expect(_ref('#1042'), findsWidgets);
        final pane = tester.getSize(find.byType(SalePanel)).width;
        expect(pane, greaterThanOrEqualTo(400));
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets('a sale refunded in full is not offered another refund', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(fullyRefunded: true),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-refunded-full',
      then: (t) => _open(t, 1042),
    );
    // The button is still there, disabled, saying why — a missing button
    // reads as a missing feature.
    final refund = tester.widget<MadarButton>(
      find.widgetWithText(MadarButton, 'Refund'),
    );
    expect(refund.enabled, isFalse);
    expect(find.text('Already refunded in full.'), findsWidgets);
  });

  // What is still on a sale that gave some money back can be voided or
  // refunded; the core says what is left.
  testWidgets('a partly refunded sale offers Refund and Void', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-refunded-part',
      then: (t) => _open(t, 1042),
    );
    final voidButton = tester.widget<MadarButton>(
      find.widgetWithText(MadarButton, 'Void sale'),
    );
    expect(voidButton.enabled, isTrue);
    final refund = tester.widget<MadarButton>(
      find.widgetWithText(MadarButton, 'Refund'),
    );
    expect(refund.enabled, isTrue);
  });

  // The sale open in the pane changed under it: another till gave its money
  // back, or this one did. What the pane says follows, in both lists.
  for (final all in [false, true]) {
    testWidgets('an open sale follows what another till did, '
        '${all ? 'every till' : 'this till'}', (tester) async {
      final bridge = _FakeBridge(refunded: false)..pastOrders = _tillOrders;
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'ipad-open-sale-follows-$all',
        then: (t) async {
          if (all) {
            ProviderScope.containerOf(
              t.element(find.byType(OrderHistoryScreen)),
            ).read(historyProvider.notifier).setScope(OrdersScope.all);
            await _frames(t);
          }
          await _open(t, 1042);
        },
      );
      expect(find.text(_en['history.refund_left_label']!), findsNothing);
      final container = ProviderScope.containerOf(
        tester.element(find.byType(OrderHistoryScreen)),
      );
      bridge.refunded = true;
      container.read(drawerTickProvider.notifier).bump();
      await tester.pump();
      expect(
        find.byType(SkeletonList),
        findsNothing,
        reason: 'the sale stays on screen while it is read again',
      );
      await _frames(tester);
      expect(find.text(_en['history.refund_left_label']!), findsOneWidget);
      bridge.fullyRefunded = true;
      container.read(drawerTickProvider.notifier).bump();
      await _frames(tester);
      expect(find.text(_en['history.refund_left_label']!), findsNothing);
      expect(
        tester
            .widget<MadarButton>(find.widgetWithText(MadarButton, 'Refund'))
            .enabled,
        isFalse,
      );
    });
  }

  testWidgets('a sale voided on another till reads voided under every till', (
    tester,
  ) async {
    final bridge = _FakeBridge(refunded: false)..pastOrders = _tillOrders;
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-open-sale-voided-elsewhere',
      then: (t) async {
        ProviderScope.containerOf(
          t.element(find.byType(OrderHistoryScreen)),
        ).read(historyProvider.notifier).setScope(OrdersScope.all);
        await _frames(t);
        await _open(t, 1042);
      },
    );
    final voidSale = find.widgetWithText(MadarButton, 'Void sale');
    expect(tester.widget<MadarButton>(voidSale).enabled, isTrue);
    const d = _detail1042;
    bridge.detail = OrderDetailView(
      id: d.id,
      orderNumber: d.orderNumber,
      status: 'voided',
      paymentLabel: d.paymentLabel,
      subtotalMinor: d.subtotalMinor,
      grossSubtotalMinor: d.grossSubtotalMinor,
      discountMinor: d.discountMinor,
      taxMinor: d.taxMinor,
      totalMinor: d.totalMinor,
      createdAt: d.createdAt,
      lines: d.lines,
      deals: d.deals,
    );
    ProviderScope.containerOf(
      tester.element(find.byType(OrderHistoryScreen)),
    ).read(drawerTickProvider.notifier).bump();
    await _frames(tester);
    expect(tester.widget<MadarButton>(voidSale).enabled, isFalse);
  });

  // A press meant for the sheet's button, landing just after the sheet went.
  testWidgets('a slow second press after a refund opens no new sheet', (
    tester,
  ) async {
    final bridge = _FakeBridge(refundLines: true);
    final refund = find.widgetWithText(MadarButton, 'Refund');
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-refund-second-press',
      then: (t) async {
        await _open(t, 1042);
        await t.ensureVisible(refund);
        await t.tap(refund);
        await _frames(t);
      },
    );
    final reason = find.text(_en['history.refund_reason_customer']!);
    await tester.ensureVisible(reason);
    await tester.tap(reason);
    await _frames(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(MadarEnterKey),
        matching: find.byWidgetPredicate(
          (b) => b is MadarButton && b.glyph == MadarGlyph.receipt,
        ),
      ),
    );
    await _frames(tester);
    expect(bridge.refundsAsked, hasLength(1));
    expect(find.byType(MadarAmountField), findsNothing, reason: 'it closed');
    for (final button in [
      refund,
      find.widgetWithText(MadarButton, 'Void sale'),
    ]) {
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byType(MadarEnterKey), findsNothing);
    }
    // Another one, meant this time.
    await tester.pump(const Duration(seconds: 3));
    await tester.tap(refund);
    await _frames(tester);
    expect(find.byType(MadarAmountField), findsOneWidget);
  });

  // TILL-U7: un-picking every line put nothing back — the amount stayed at
  // the last sum, and a money-only refund then silently used it.
  testWidgets('un-picking every refund line puts back what is left', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(refundLines: true),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-refund-unpick',
      then: (t) => _open(t, 1042),
    );
    final refund = find.widgetWithText(MadarButton, 'Refund');
    await tester.ensureVisible(refund);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(refund);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    int? amount() => tester
        .widget<MadarAmountField>(find.byType(MadarAmountField))
        .amountMinor;
    MadarStepper stepper() =>
        tester.widget<MadarStepper>(find.byType(MadarStepper));
    expect(amount(), 19000, reason: 'opens on what is left');
    stepper().onChanged(1);
    await tester.pump();
    expect(amount(), 6500, reason: 'follows the picked Latte');
    stepper().onChanged(0);
    await tester.pump();
    expect(amount(), 19000, reason: 'nothing picked: what is left again');
  });

  for (final arabic in [false, true]) {
    for (final size in [_ipad, _phone]) {
      final tag =
          '${size == _ipad ? 'ipad' : 'phone'}'
          '-${arabic ? 'ar' : 'en'}';
      testWidgets('a refund goes back by two ways, $tag', (tester) async {
        final bridge = _FakeBridge(refundLines: true, arabic: arabic);
        String w(String key) => (arabic ? _ar : _en)[key]!;
        final split = find.byType(SplitAllocator);
        await _shoot(
          tester,
          screen: const OrderHistoryScreen(),
          bridge: bridge,
          size: size,
          theme: MadarTheme.light(),
          name: 'refund-two-ways-$tag',
          then: (t) async {
            await _open(t, 1042);
            final refund = find.widgetWithText(
              MadarButton,
              w('history.refund_sale'),
            );
            await t.ensureVisible(refund);
            await t.tap(refund);
            await _frames(t);
            final many = find.text(w('order.split_payment'));
            await t.ensureVisible(many);
            await t.tap(many);
            await _frames(t);
            t
                .widget<MadarAmountField>(
                  find
                      .descendant(
                        of: split,
                        matching: find.byType(MadarAmountField),
                      )
                      .first,
                )
                .onAmountMinor!(4000);
            await _frames(t);
            await t.ensureVisible(split);
            await _frames(t);
          },
        );
        final reason = find.text(w('history.refund_reason_customer'));
        await tester.ensureVisible(reason);
        await tester.tap(reason);
        await _frames(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(MadarEnterKey),
            matching: find.byWidgetPredicate(
              (b) => b is MadarButton && b.glyph == MadarGlyph.receipt,
            ),
          ),
        );
        _uncut(tester);
        await _frames(tester);
        expect(bridge.refundsAsked.single[#legs], const [
          MoneyLeg(method: 'cash', amountMinor: 4000),
          MoneyLeg(method: 'card', amountMinor: 15000),
        ]);
      });
    }
  }

  // Two tills emptied a sale, each without hearing of the other: the tip never
  // went back. The one thing left to do on it is said and offered.
  for (final arabic in [false, true]) {
    for (final size in [_ipad, _phone]) {
      final tag =
          '${size == _ipad ? 'ipad' : 'phone'}'
          '-${arabic ? 'ar' : 'en'}';
      testWidgets('what a voided sale still holds goes back, $tag', (
        tester,
      ) async {
        final bridge = _FakeBridge(arabic: arabic)..stillHeld = 500;
        String w(String key) => (arabic ? _ar : _en)[key]!;
        final give = find.byKey(const ValueKey('sale.give_rest'));
        await _shoot(
          tester,
          screen: const OrderHistoryScreen(),
          bridge: bridge,
          size: size,
          theme: MadarTheme.light(),
          name: 'still-held-$tag',
          then: (t) async {
            await _open(t, 1039);
            await t.ensureVisible(give);
            await _frames(t);
          },
        );
        expect(find.byKey(const ValueKey('sale.still_held')), findsOneWidget);
        await tester.tap(give);
        await _frames(tester);
        // All of it, as money: no items to pick, no amount to type.
        expect(find.byKey(const ValueKey('refund.rest')), findsOneWidget);
        expect(find.byType(MadarAmountField), findsNothing);
        expect(find.byType(MadarStepper), findsNothing);
        final reason = find.text(w('history.refund_reason_customer'));
        await tester.ensureVisible(reason);
        await tester.tap(reason);
        await _frames(tester);
        await tester.tap(
          find.descendant(
            of: find.byType(MadarEnterKey),
            matching: find.byWidgetPredicate(
              (b) => b is MadarButton && b.glyph == MadarGlyph.receipt,
            ),
          ),
        );
        _uncut(tester);
        await _frames(tester);
        final asked = bridge.refundsAsked.single;
        expect(asked[#orderId], 'o-1039');
        expect(asked[#lines], isEmpty);
        expect(asked[#paymentId], isNull);
        final legs = asked[#legs] as List<MoneyLeg>;
        expect(legs.fold<int>(0, (n, l) => n + l.amountMinor), 500);
      });
    }
  }

  testWidgets('a voided sale that holds nothing offers nothing', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-voided-holds-nothing',
      then: (t) => _open(t, 1039),
    );
    expect(find.byKey(const ValueKey('sale.still_held')), findsNothing);
    expect(find.byKey(const ValueKey('sale.give_rest')), findsNothing);
  });

  // At the largest text a till offers no word on a button is cut.
  for (final arabic in [false, true]) {
    final tag = arabic ? 'ar' : 'en';
    testWidgets('large text cuts no button of a refund, $tag', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      String w(String key) => (arabic ? _ar : _en)[key]!;
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: _FakeBridge(refundLines: true, arabic: arabic),
        size: _phone,
        theme: MadarTheme.light(),
        name: 'refund-large-text-$tag',
        then: (t) async {
          await _open(t, 1042);
          final refund = find.widgetWithText(
            MadarButton,
            w('history.refund_sale'),
          );
          await t.ensureVisible(refund);
          await t.tap(refund);
          await _frames(t);
          final many = find.text(w('order.split_payment'));
          await t.ensureVisible(many);
          await t.tap(many);
          await _frames(t);
          final split = find.byType(SplitAllocator);
          await t.ensureVisible(split);
          await _frames(t);
          _uncut(t);
          expect(_cutIn(t, find.byType(MoneyGoesBack)), isEmpty);
        },
      );
    });
  }

  // A cashier who sees nothing presses again: why a press did nothing stands
  // right above the buttons, whatever the sheet, the window and the text.
  group('why nothing happened is read without scrolling', () {
    for (final arabic in [false, true]) {
      for (final room in kMoneySheetRooms) {
        final tag = '${room.name}, ${arabic ? 'ar' : 'en'}';
        String w(String key) => (arabic ? _ar : _en)[key]!;

        Future<void> openSheet(
          WidgetTester t,
          _FakeBridge bridge,
          int sale,
          Finder press,
        ) async {
          await _shoot(
            t,
            screen: const OrderHistoryScreen(),
            bridge: bridge,
            size: _ipad,
            theme: MadarTheme.light(),
            name: 'refused',
            then: (t) async {
              await _open(t, sale);
              await t.ensureVisible(press);
              await _frames(t);
              await t.tap(press);
              await _frames(t);
            },
          );
          _roomOf(t, room);
          await _frames(t);
          // The page behind may not fit over a keyboard; the sheet must.
          t.takeException();
          _fits(t);
        }

        final send = find.descendant(
          of: find.byType(MadarEnterKey),
          matching: find.byWidgetPredicate(
            (b) =>
                b is MadarButton &&
                (b.glyph == MadarGlyph.receipt || b.glyph == MadarGlyph.trash),
          ),
        );
        Future<void> pressSend(WidgetTester t) async {
          await t.ensureVisible(send);
          await _frames(t);
          await t.tap(send);
          await _frames(t);
          expect(t.takeException(), isNull);
          _fits(t);
        }

        Future<void> pick(WidgetTester t, String words) async {
          final chip = find.descendant(
            of: find.byType(MadarEnterKey),
            matching: find.text(words),
          );
          await t.ensureVisible(chip);
          await _frames(t);
          await t.tap(chip);
          await _frames(t);
        }

        Future<void> note(WidgetTester t) async {
          final field = find
              .descendant(
                of: find.byType(MadarEnterKey),
                matching: find.byType(EditableText),
              )
              .last;
          await t.ensureVisible(field);
          await t.enterText(field, 'x');
          await _frames(t);
        }

        const refused = MadarError.validation(field: 'amount', detail: 'no');

        /// No reason, then refused by the server, then said again after a
        /// change and a new press.
        Future<void> walk(
          WidgetTester t,
          FakeMoneyBack money,
          String reason, {
          bool ways = true,
        }) async {
          await pressSend(t);
          _saidInView(t, 'no reason');
          expect(find.text(w('history.reason_required')), findsOneWidget);
          await pick(t, reason);
          expect(_refusal, findsNothing, reason: 'a reason was picked');
          money.refuse = refused;
          await pressSend(t);
          _saidInView(t, 'refused');
          await note(t);
          expect(_refusal, findsNothing, reason: 'the note changed');
          money.refuse = refused;
          await pressSend(t);
          _saidInView(t, 'refused again');
          if (!ways) return;
          await pick(t, arabic ? 'فيزا' : 'Card');
          expect(_refusal, findsNothing, reason: 'another way was picked');
        }

        testWidgets('refund, $tag', (t) async {
          final bridge = _FakeBridge(refundLines: true, arabic: arabic);
          await openSheet(
            t,
            bridge,
            1042,
            find.widgetWithText(MadarButton, w('history.refund_sale')),
          );
          await walk(t, bridge.money, w('history.refund_reason_customer'));
        });

        testWidgets('give it back, $tag', (t) async {
          final bridge = _FakeBridge(arabic: arabic)..stillHeld = 500;
          await openSheet(
            t,
            bridge,
            1039,
            find.byKey(const ValueKey('sale.give_rest')),
          );
          await walk(t, bridge.money, w('history.refund_reason_customer'));
        });

        for (final byItem in [false, true]) {
          testWidgets('void, by item $byItem, $tag', (t) async {
            final bridge = _FakeBridge(refunded: false, arabic: arabic);
            await openSheet(
              t,
              bridge,
              1042,
              find.widgetWithText(MadarButton, w('history.void_sale')),
            );
            if (byItem) {
              t
                  .widget<MadarStepper>(
                    find.descendant(
                      of: find.byKey(const ValueKey('void.line.li-latte')),
                      matching: find.byType(MadarStepper),
                    ),
                  )
                  .onChanged(1);
              await _frames(t);
            }
            await walk(t, bridge.money, w('void.reason_mistake'));
          });
        }
      }
    }
  });

  group('a bill two tills were paid for', () {
    const own = HubPaymentView(
      paymentId: 'p-1',
      device: 'Till 1',
      time: '9:40 PM',
      amountMinor: 24000,
      leftMinor: 24000,
      isSale: true,
      method: 'cash',
      drawer: 'Till 1',
    );
    const other = HubPaymentView(
      paymentId: 'p-2',
      device: 'Till 2',
      time: '9:41 PM',
      amountMinor: 24000,
      leftMinor: 20000,
      isSale: false,
      method: 'card',
      drawer: 'This till',
    );

    Future<_FakeBridge> open(
      WidgetTester tester,
      List<HubPaymentView> payments, {
      bool full = false,
      int sale = 1042,
      String? warning,
    }) async {
      final bridge = _FakeBridge(refundLines: true, fullyRefunded: full)
        ..warning = warning
        ..payments = payments;
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'ipad-refund-two-payments-$full-$sale',
        then: (t) => _open(t, sale),
      );
      final refund = find.widgetWithText(MadarButton, 'Refund');
      await tester.ensureVisible(refund);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(refund);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      return bridge;
    }

    int? amount(WidgetTester tester) => tester
        .widget<MadarAmountField>(find.byType(MadarAmountField))
        .amountMinor;
    Finder payment(String id) => find.byKey(ValueKey('refund.payment.$id'));
    Future<void> give(WidgetTester tester) async {
      final inSheet = find.byType(MadarEnterKey);
      final reason = find.descendant(
        of: inSheet,
        matching: find.text('Customer asked'),
      );
      await tester.ensureVisible(reason);
      await tester.tap(reason);
      await tester.pump();
      tester
          .widget<MadarButton>(
            find.descendant(
              of: inSheet,
              matching: find.byWidgetPredicate(
                (w) => w is MadarButton && w.glyph == MadarGlyph.receipt,
              ),
            ),
          )
          .onTap();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('the person picks which payment is given back', (tester) async {
      final bridge = await open(tester, [own, other]);
      expect(find.textContaining('Till 2 · 9:41 PM'), findsOneWidget);
      await give(tester);
      expect(
        bridge.refundsAsked,
        isEmpty,
        reason: 'nothing goes back unpicked',
      );
      await tester.ensureVisible(payment('p-1'));
      await tester.tap(payment('p-1'));
      await tester.pump();
      expect(amount(tester), 19000, reason: 'the sale, less what went back');
      expect(find.byType(MadarStepper), findsOneWidget);
      await tester.tap(payment('p-2'));
      await tester.pump();
      expect(amount(tester), 20000, reason: 'what is left of that payment');
      expect(bridge.plannedFor.last, 'card', reason: 'as that one was paid');
      // Its own till is closed: the money comes from here.
      final drawer = find.byKey(const ValueKey('refund.drawer'));
      expect(tester.widget<Text>(drawer).data, contains('This till'));
      expect(find.byType(MadarStepper), findsNothing, reason: 'money only');
      await give(tester);
      expect(bridge.refundsAsked.single[#paymentId], 'p-2');
      expect(bridge.refundsAsked.single[#legs], const [
        MoneyLeg(method: 'card', amountMinor: 20000),
      ]);
      expect(bridge.refundsAsked.single[#lines], isEmpty);
    });

    testWidgets('more given back than was paid is said on the sale', (
      tester,
    ) async {
      const words = 'More money was given back than was paid';
      await open(tester, [own, other], warning: words);
      expect(find.text(words), findsOneWidget);
    });

    testWidgets('the other one can still go back once the sale has', (
      tester,
    ) async {
      final bridge = await open(tester, [other], full: true);
      expect(amount(tester), 20000);
      await give(tester);
      expect(bridge.refundsAsked.single[#paymentId], 'p-2');
    });

    testWidgets('and once the sale is voided: only that money, no items', (
      tester,
    ) async {
      final bridge = await open(tester, [other], sale: 1039);
      expect(amount(tester), 20000);
      expect(find.byType(MadarStepper), findsNothing);
      await give(tester);
      expect(bridge.refundsAsked.single[#paymentId], 'p-2');
      expect(bridge.refundsAsked.single[#legs], const [
        MoneyLeg(method: 'card', amountMinor: 20000),
      ]);
    });

    testWidgets('a voided sale with nobody else paid has nothing to refund', (
      tester,
    ) async {
      await open(tester, [own], sale: 1039);
      expect(find.byType(MadarAmountField), findsNothing);
      expect(
        tester
            .widget<MadarButton>(find.widgetWithText(MadarButton, 'Refund'))
            .enabled,
        isFalse,
      );
    });
  });

  // The sheet took the whole sale as its limit when it opened before the
  // earlier refunds were read, and never looked again: the cash went out twice.
  for (final read in [true, false]) {
    testWidgets('Refund pressed before the earlier refunds are read waits for '
        'them ${read ? 'and offers what is left' : 'and says they failed'}', (
      tester,
    ) async {
      final answer = Completer<void>();
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: _FakeBridge(refundLines: true)..refundsAnswer = answer,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'ipad-refund-early-$read',
        then: (t) => _open(t, 1042),
      );
      final refund = find.widgetWithText(MadarButton, 'Refund');
      await tester.ensureVisible(refund);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(refund);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      bool waiting() => tester
          .widget<MadarButton>(
            find.descendant(
              of: find.byType(MadarEnterKey),
              matching: find.byWidgetPredicate(
                (w) => w is MadarButton && w.glyph == MadarGlyph.receipt,
              ),
            ),
          )
          .loading;
      expect(waiting(), isTrue, reason: 'nothing goes back before the answer');

      read
          ? answer.complete()
          : answer.completeError(const MadarError.offline(detail: 'x'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(waiting(), isFalse);
      expect(
        tester
            .widget<MadarAmountField>(find.byType(MadarAmountField))
            .amountMinor,
        read ? 19000 : 19600,
      );
      expect(
        find.text(
          'Could not check whether some of this sale was already refunded.',
        ),
        read ? findsNothing : findsOneWidget,
      );
    });
  }

  testWidgets('a sale refunded in full earns no points', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(fullyRefunded: true),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-refunded-full-no-points',
      then: (t) => _open(t, 1042),
    );
    expect(find.widgetWithText(MadarButton, 'Add points'), findsNothing);
  });

  // A sale already rung gets its customer after the fact: the row picks one
  // through the customer sheet, the core is told which SALE and which
  // CUSTOMER, the row then reads the core's answer back, and the close tile
  // takes them off again.
  testWidgets('a rung sale: attach a customer, then take them off', (
    tester,
  ) async {
    final bridge = _FakeBridge();
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: bridge,
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-attach-customer',
      then: (t) => _open(t, 1042),
    );
    // Nobody on the sale yet: the row offers the search.
    expect(find.text('Name or phone'), findsOneWidget);
    // The row sits under the sale's lines, below the fold of the panel.
    await tester.ensureVisible(find.text('Name or phone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name or phone'));
    await tester.pumpAndSettle();
    expect(find.text('Customer for this order'), findsOneWidget);
    await tester.tap(find.text('Mona Adel'));
    await tester.pumpAndSettle();

    expect(bridge.attaches, hasLength(1));
    final (orderId, customerId) = bridge.attaches.single;
    expect(customerId, 'c-mona');
    expect(
      orderId,
      _tillOrders.firstWhere((o) => o.orderNumber == 1042).id,
      reason: 'the sale that is open, by the id the core knows it by',
    );
    // The row is the core's answer, not the sheet's pick echoed back.
    expect(find.text('Mona Adel · Member'), findsOneWidget);
    expect(find.text('Name or phone'), findsNothing);

    await tester.ensureVisible(find.bySemanticsLabel('Remove customer'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('Remove customer'));
    await tester.pumpAndSettle();
    expect(bridge.attaches.last, (orderId, null));
    expect(find.text('Name or phone'), findsOneWidget);
  });

  testWidgets('the void sheet: reason chips, one danger button', (
    tester,
  ) async {
    // Void always restores stock now (owner rule, stream 8): no restock
    // toggle — the choice was removed, not defaulted.
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(refunded: false),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-void',
      then: (t) async {
        await _open(t, 1042);
        await t.tap(find.widgetWithText(MadarButton, 'Void sale'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 600));
        await t.pump(const Duration(milliseconds: 600));
      },
    );
    expect(find.text('Quality issue'), findsOneWidget);
    expect(find.text('Restock ingredients'), findsNothing);
    final confirm = tester.widget<MadarButton>(
      find.byKey(const ValueKey('void.confirm')),
    );
    expect(confirm.variant, MadarButtonVariant.danger);
  });

  // The refund sheet and "Give the rest": a refusal never widens what goes back.
  // What was voided since is not paid any more: the row and the sale say
  // what stands.
  for (final arabic in [false, true]) {
    testWidgets('a sale voided in part says so, with what stands, arabic '
        '$arabic', (tester) async {
      final w = arabic ? _ar : _en;
      final bridge = _FakeBridge(arabic: arabic, refunded: false)
        ..tillOrders = [
          _order(1042, at: '2026-09-12T19:31:00Z', voided: 3500),
          _order(1041, at: '2026-09-12T19:28:00Z', total: 4500, backed: 1000),
          _order(1040, at: '2026-09-12T19:20:00Z', total: 5000),
        ];
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: const Size(1280, 720),
        theme: MadarTheme.light(),
        name: 'part-voided-$arabic',
      );
      Finder said(String key) => find.descendant(
        of: find.byType(OrdersTable),
        matching: find.text(w[key]!),
      );
      expect(said('history.status_part_voided'), findsOneWidget);
      expect(said('history.status_part_refunded'), findsOneWidget);
      expect(said('history.status_paid'), findsOneWidget);
      Finder inList(String figure) => find.descendant(
        of: find.byType(OrdersTable),
        matching: find.textContaining(figure),
      );
      expect(inList('161.00'), findsOneWidget);
      expect(inList('196.00'), findsNothing);
      // Money that went back is another act: the sale was still that much.
      expect(inList('45.00'), findsOneWidget);
      await _open(tester, 1042);
      final stands = tester.widget<MadarSummaryLine>(
        find.byKey(const ValueKey('sale-stands')),
      );
      expect((stands.label, stands.minor), (w['receipt.total_left'], 16100));
      await tester.ensureVisible(find.byKey(const ValueKey('sale-stands')));
      await _frames(tester);
      // The VAT is the whole sale's: it stands with that total, not under the
      // one that is left.
      expect(
        tester.getTopLeft(find.text(w['history.vat_included']!)).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('sale-stands'))).dy,
        ),
      );
      await _capture(tester, 'part-voided-$arabic-open');
    });
  }

  group('a refused refund', () {
    const changed = MadarError.validation(field: 'amount', detail: 'changed');
    final send = find.descendant(
      of: find.byType(MadarEnterKey),
      matching: find.byWidgetPredicate(
        (b) => b is MadarButton && b.glyph == MadarGlyph.receipt,
      ),
    );

    Future<void> choose(WidgetTester t, String words) async {
      final chip = find.descendant(
        of: find.byType(MadarEnterKey),
        matching: find.text(words),
      );
      await t.ensureVisible(chip);
      await t.tap(chip);
      await _frames(t);
    }

    Future<void> tapSend(WidgetTester t) async {
      await t.tap(send);
      await _frames(t);
    }

    Future<void> note(WidgetTester t) async {
      final field = find
          .descendant(
            of: find.byType(MadarEnterKey),
            matching: find.byType(EditableText),
          )
          .last;
      await t.ensureVisible(field);
      await t.enterText(field, 'why');
      await _frames(t);
    }

    Future<_FakeBridge> open(
      WidgetTester tester, {
      bool rest = false,
      bool arabic = false,
    }) async {
      final bridge = _FakeBridge(refundLines: true, arabic: arabic);
      if (rest) bridge.stillHeld = 500;
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'refund-refused-$rest-$arabic',
        then: (t) async {
          await _open(t, rest ? 1039 : 1042);
          final press = rest
              ? find.byKey(const ValueKey('sale.give_rest'))
              : find.widgetWithText(
                  MadarButton,
                  (arabic ? _ar : _en)['history.refund_sale']!,
                );
          await t.ensureVisible(press);
          await t.tap(press);
          await _frames(t);
        },
      );
      return bridge;
    }

    MadarStepper stepper(WidgetTester t) =>
        t.widget<MadarStepper>(find.byType(MadarStepper));
    MadarAmountField field(WidgetTester t) =>
        t.widget<MadarAmountField>(find.byType(MadarAmountField));
    int total(Map<Symbol, dynamic> asked) => (asked[#legs] as List<MoneyLeg>)
        .fold<int>(0, (n, l) => n + l.amountMinor);

    for (final rest in [false, true]) {
      for (final arabic in [false, true]) {
        testWidgets('"Other" asks for its note first, rest $rest, arabic '
            '$arabic', (tester) async {
          final w = arabic ? _ar : _en;
          final bridge = await open(tester, rest: rest, arabic: arabic);
          if (!rest) {
            stepper(tester).onChanged(1);
            await _frames(tester);
          }
          tester.view.physicalSize = const Size(1280, 720);
          await _frames(tester);
          _noteSays(w, optional: true);
          await choose(tester, w['history.refund_reason_other']!);
          _noteSays(w, optional: false);
          await tapSend(tester);
          expect(bridge.refundsAsked, isEmpty);
          expect(find.text(w['err.note_for_other']!), findsOneWidget);
          _noteInView(tester);
          await note(tester);
          await tapSend(tester);
          final asked = bridge.refundsAsked.single;
          expect(total(asked), rest ? 500 : 6500);
          expect(
            asked[#lines],
            rest
                ? isEmpty
                : const [RefundLinePick(orderItemId: 'li-latte', qty: 1)],
          );
        });
      }
    }

    testWidgets('keeps its items and its amount', (tester) async {
      final bridge = await open(tester);
      stepper(tester).onChanged(1);
      await _frames(tester);
      field(tester).onAmountMinor!(4000);
      await _frames(tester);
      await choose(tester, 'Customer asked');
      for (final fail in [false, true]) {
        bridge
          ..money.refuse = changed
          ..refundsFail = fail;
        await tapSend(tester);
        expect(find.textContaining('changed'), findsOneWidget);
        expect(stepper(tester).value, 1);
        expect(field(tester).amountMinor, 4000);
      }
      await tapSend(tester);
      expect(bridge.refundsAsked, hasLength(3));
      for (final asked in bridge.refundsAsked) {
        expect(total(asked), 4000);
        expect(asked[#lines], const [
          RefundLinePick(orderItemId: 'li-latte', qty: 1),
        ]);
      }
    });

    testWidgets('its items went back elsewhere: nothing is picked, no amount '
        'stands in for them, and it is said', (tester) async {
      final bridge = await open(tester);
      stepper(tester).onChanged(1);
      await _frames(tester);
      await choose(tester, 'Customer asked');
      bridge
        ..money.refuse = changed
        ..refundedNow = 18000
        ..refundable = const [
          RefundableLineView(
            orderItemId: 'li-latte',
            name: 'Latte',
            soldQty: 2,
            refundableQty: 0,
            unitShareMinor: 6500,
          ),
        ];
      await tapSend(tester);
      expect(stepper(tester).value, 0);
      expect(field(tester).amountMinor, 0);
      expect(find.text(_en['giveback.picks_gone']!), findsOneWidget);
      await tapSend(tester);
      expect(bridge.refundsAsked, hasLength(1));
      expect(find.text(_en['err.amount_zero']!), findsOneWidget);
    });

    testWidgets('the rest changed: read again, and that is what goes back', (
      tester,
    ) async {
      final bridge = await open(tester, rest: true);
      await choose(tester, 'Customer asked');
      bridge
        ..money.refuse = changed
        ..stillHeld = 300;
      await tapSend(tester);
      expect(find.textContaining('changed'), findsOneWidget);
      await tapSend(tester);
      expect([for (final a in bridge.refundsAsked) total(a)], [500, 300]);
    });

    testWidgets('the amount is locked and the X is off while it is sent', (
      tester,
    ) async {
      final bridge = await open(tester);
      await choose(tester, 'Customer asked');
      final sent = bridge.money.sending = Completer<void>();
      await tapSend(tester);
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: find.byType(MadarAmountField),
                matching: find.byType(TextField),
              ),
            )
            .readOnly,
        isTrue,
      );
      final x = find.descendant(
        of: find.byType(MadarEnterKey),
        matching: find.byType(MadarHeaderAction),
      );
      await tester.ensureVisible(x);
      expect(tester.widget<MadarHeaderAction>(x).enabled, isFalse);
      await tester.tap(x);
      await _frames(tester);
      expect(send, findsOneWidget);
      await tester.tapAt(const Offset(4, 4));
      await _frames(tester);
      expect(send, findsNothing);
      sent.complete();
      await _frames(tester);
      expect(tester.takeException(), isNull);
      expect(bridge.refundsAsked, hasLength(1));
    });
  });

  group('items of a paid sale are voided', () {
    Future<_FakeBridge> open(
      WidgetTester tester, {
      bool arabic = false,
      Size size = _ipad,
      String name = 'void-lines',
      void Function(_FakeBridge)? set,
      Future<void> Function(WidgetTester)? then,
    }) async {
      final bridge = _FakeBridge(refunded: false, arabic: arabic);
      set?.call(bridge);
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: size,
        theme: MadarTheme.light(),
        name:
            '$name-${size == _ipad ? 'ipad' : 'phone'}'
            '-${arabic ? 'ar' : 'en'}',
        then: (t) async {
          await _open(t, 1042);
          final press = find.widgetWithText(
            MadarButton,
            (arabic ? _ar : _en)['history.void_sale']!,
          );
          await t.ensureVisible(press);
          await t.tap(press);
          await _frames(t);
          await then?.call(t);
        },
      );
      return bridge;
    }

    MadarStepper stepper(WidgetTester t, String id) => t.widget(
      find.descendant(
        of: find.byKey(ValueKey('void.line.$id')),
        matching: find.byType(MadarStepper),
      ),
    );
    Finder confirm() => find.byKey(const ValueKey('void.confirm'));
    Future<void> press(WidgetTester t, {bool arabic = false}) async {
      final reason = find.text((arabic ? _ar : _en)['void.reason_mistake']!);
      await t.ensureVisible(reason);
      await t.tap(reason);
      await _frames(t);
      await t.tap(confirm());
      await _frames(t);
    }

    testWidgets('a whole void is a reason and one press, as before', (
      tester,
    ) async {
      final bridge = await open(tester);
      expect(stepper(tester, 'li-latte').value, 2);
      expect(tester.widget<MadarButton>(confirm()).label, 'Void sale');
      expect(find.text(_en['void.all_picked']!), findsOneWidget);
      await press(tester);
      final v = bridge.money.voids.single;
      expect(v[#lines], isNull, reason: 'everything');
      expect(v[#legs], const [MoneyLeg(method: 'cash', amountMinor: 24000)]);
    });

    for (final arabic in [false, true]) {
      for (final size in [_ipad, _phone]) {
        testWidgets('one of two, the money by two ways '
            '(${size.width}, arabic $arabic)', (tester) async {
          final bridge = await open(
            tester,
            arabic: arabic,
            size: size,
            name: 'void-one',
            then: (t) async {
              stepper(t, 'li-latte').onChanged(1);
              await _frames(t);
              stepper(t, 'li-cake').onChanged(0);
              await _frames(t);
              final split = find.text(
                (arabic ? _ar : _en)['order.split_payment']!,
              );
              await t.ensureVisible(split);
              await t.tap(split);
              await _frames(t);
              final amounts = find.byType(MadarAmountField);
              t.widget<MadarAmountField>(amounts.first).onAmountMinor!(2500);
              await _frames(t);
            },
          );
          expect(find.byType(SplitAllocator), findsOneWidget);
          expect(
            tester.widget<MadarButton>(confirm()).label,
            arabic ? 'إبطال صنف واحد' : 'Void 1 item',
          );
          _uncut(tester);
          await press(tester, arabic: arabic);
          final v = bridge.money.voids.single;
          expect(v[#lines], const [
            RefundLinePick(orderItemId: 'li-latte', qty: 1),
          ]);
          expect(v[#legs], const [
            MoneyLeg(method: 'cash', amountMinor: 2500),
            MoneyLeg(method: 'card', amountMinor: 4000),
          ]);
        });
      }
    }

    for (final arabic in [false, true]) {
      for (final size in [_ipad, _phone]) {
        testWidgets('it says that every item is picked '
            '(${size.width}, arabic $arabic)', (tester) async {
          await open(tester, arabic: arabic, size: size, name: 'void-all');
          final w = arabic ? _ar : _en;
          expect(find.text(w['void.all_picked']!), findsOneWidget);
          _uncut(tester);
        });
      }
    }

    // At the largest text a till offers no word on a button is cut.
    for (final arabic in [false, true]) {
      testWidgets('large text cuts no button, arabic $arabic', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.6;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await open(
          tester,
          arabic: arabic,
          size: _phone,
          name: 'void-large-text',
          then: (t) async {
            stepper(t, 'li-latte').onChanged(1);
            await _frames(t);
          },
        );
        _uncut(tester);
      });
    }

    testWidgets('nothing picked, or a split short of it, sends nothing', (
      tester,
    ) async {
      final bridge = await open(tester);
      await tester.tap(find.text('Pick none'));
      await _frames(tester);
      expect(find.text(_en['void.none_picked']!), findsOneWidget);
      expect(tester.widget<MadarButton>(confirm()).label, 'Void items');
      await press(tester);
      expect(find.text('Pick the items first.'), findsOneWidget);
      await tester.tap(find.text('Pick all'));
      await _frames(tester);
      final split = find.text(_en['order.split_payment']!);
      await tester.ensureVisible(split);
      await tester.tap(split);
      await _frames(tester);
      await tester.tap(confirm());
      await _frames(tester);
      expect(
        find.text("The amounts don't add up to what goes back."),
        findsOneWidget,
      );
      expect(bridge.money.voids, isEmpty);
    });

    // No answer: the same press again is the same act. Anything changed since
    // is another.
    testWidgets('pressed again after no answer it is the same act', (
      tester,
    ) async {
      final bridge = await open(
        tester,
        set: (b) => b.money.refuse = const MadarError.offline(detail: 'x'),
      );
      await press(tester);
      bridge.money.refuse = const MadarError.offline(detail: 'x');
      await tester.tap(confirm());
      await _frames(tester);
      stepper(tester, 'li-latte').onChanged(1);
      await _frames(tester);
      await tester.tap(confirm());
      await _frames(tester);
      final acts = [for (final v in bridge.money.voids) v[#act]];
      expect(acts, hasLength(3));
      expect(acts[0], acts[1]);
      expect(acts[2], isNot(acts[0]));
    });

    // Another till took units off it meanwhile: said, and read again.
    testWidgets('a sale that changed is read again', (tester) async {
      final bridge = await open(
        tester,
        set: (b) => b.money.refuse = const MadarError.validation(
          field: 'amount',
          detail: 'This sale changed.',
        ),
      );
      bridge.money.lines = [bridge.money.lines.last];
      await press(tester);
      expect(find.textContaining('This sale changed.'), findsOneWidget);
      expect(find.byKey(const ValueKey('void.line.li-latte')), findsNothing);
      expect(find.byKey(const ValueKey('void.line.li-cake')), findsOneWidget);
    });

    // What is left is the main device's figure: this till has not heard of
    // what went back on another.
    for (final arabic in [false, true]) {
      testWidgets('what is left, and what to press next, arabic $arabic', (
        tester,
      ) async {
        const words =
            'Part of this sale already went back. What is left is EGP 60.00.';
        final w = arabic ? _ar : _en;
        final bridge = await open(
          tester,
          arabic: arabic,
          size: _phone,
          name: 'void-part-gone',
          set: (b) => b.money.refuse = const MadarError.forbidden(
            resource: 'HUB_REFUND_TOO_BIG',
            action: words,
          ),
        );
        await press(tester, arabic: arabic);
        // And what to do next, a press away.
        final said = find.text('$words ${w['void.pick_what_is_left']}');
        expect(said, findsOneWidget);
        _uncut(tester);
        final pick = find.byKey(const ValueKey('void.pick_left'));
        await tester.ensureVisible(pick);
        await tester.tap(pick);
        await _frames(tester);
        expect(said, findsNothing);
        expect(find.text(w['void.none_picked']!).hitTestable(), findsOneWidget);
        bridge.money.refuse = null;
        stepper(tester, 'li-latte').onChanged(1);
        await _frames(tester);
        await tester.tap(confirm());
        await _frames(tester);
        expect(bridge.money.voids.last[#lines], const [
          RefundLinePick(orderItemId: 'li-latte', qty: 1),
        ]);
      });
    }

    // Its items cannot be picked: a refund gives back what is left.
    testWidgets('a part gone of a sale without items points at the refund', (
      tester,
    ) async {
      await open(
        tester,
        set: (b) => b.money
          ..wholeOnly = 'Only the whole sale.'
          ..refuse = const MadarError.forbidden(
            resource: 'HUB_REFUND_TOO_BIG',
            action: 'Part went back.',
          ),
      );
      await press(tester);
      expect(
        find.text('Part went back. ${_en['void.refund_what_is_left']}'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('void.pick_left')), findsNothing);
    });

    // ── What goes out is what the button says ─────────────────────────────

    const changed = MadarError.validation(field: 'amount', detail: 'changed');
    const oneLatte = [RefundLinePick(orderItemId: 'li-latte', qty: 1)];

    String label(WidgetTester t) => t.widget<MadarButton>(confirm()).label;
    bool waiting(WidgetTester t) => t.widget<MadarButton>(confirm()).loading;

    /// Keeps one latte, leaves the rest on the sale.
    Future<void> keepOne(WidgetTester t) async {
      stepper(t, 'li-cake').onChanged(0);
      await _frames(t);
      stepper(t, 'li-latte').onChanged(1);
      await _frames(t);
    }

    Future<void> choose(
      WidgetTester t,
      String key, {
      bool arabic = false,
    }) async {
      final chip = find.descendant(
        of: find.byType(MadarEnterKey),
        matching: find.text((arabic ? _ar : _en)[key]!),
      );
      await t.ensureVisible(chip);
      await t.tap(chip);
      await _frames(t);
    }

    Future<void> note(WidgetTester t) async {
      final field = find
          .descendant(
            of: find.byType(MadarEnterKey),
            matching: find.byType(EditableText),
          )
          .last;
      await t.ensureVisible(field);
      await t.enterText(field, 'why');
      await _frames(t);
    }

    for (final arabic in [false, true]) {
      testWidgets('"Other" asks for its note before anything is sent, and the '
          'one item picked stays the one item, arabic $arabic', (tester) async {
        final bridge = await open(tester, arabic: arabic, then: keepOne);
        tester.view.physicalSize = const Size(1280, 720);
        await _frames(tester);
        _noteSays(arabic ? _ar : _en, optional: true);
        await choose(tester, 'void.reason_other', arabic: arabic);
        _noteSays(arabic ? _ar : _en, optional: false);
        await tester.tap(confirm());
        await _frames(tester);
        expect(bridge.money.voids, isEmpty);
        expect(
          find.text((arabic ? _ar : _en)['err.note_for_other']!),
          findsOneWidget,
        );
        _noteInView(tester);
        expect(label(tester), arabic ? 'إبطال صنف واحد' : 'Void 1 item');
        await note(tester);
        await tester.tap(confirm());
        await _frames(tester);
        final v = bridge.money.voids.single;
        expect(v[#lines], oneLatte);
        expect(v[#note], 'why');
        expect(bridge.wholeVoids, isEmpty);
      });
    }

    testWidgets('refused, then pressed again: still the one item', (
      tester,
    ) async {
      final bridge = await open(
        tester,
        then: keepOne,
        set: (b) => b.money.refuse = changed,
      );
      await press(tester);
      expect(stepper(tester, 'li-latte').value, 1);
      expect(stepper(tester, 'li-cake').value, 0);
      expect(label(tester), 'Void 1 item');
      await note(tester);
      await tester.tap(confirm());
      await _frames(tester);
      expect(bridge.money.voids, hasLength(2));
      for (final v in bridge.money.voids) {
        expect(v[#lines], oneLatte);
      }
      expect(bridge.wholeVoids, isEmpty);
    });

    testWidgets('refused, and the sale cannot be read again: still the one '
        'item', (tester) async {
      final bridge = await open(
        tester,
        then: keepOne,
        set: (b) => b.money.refuse = changed,
      );
      bridge.money.unread = true;
      await press(tester);
      expect(label(tester), 'Void 1 item');
      expect(find.text(_en['void.items_unread']!), findsNothing);
      await tester.tap(confirm());
      await _frames(tester);
      expect(bridge.wholeVoids, isEmpty);
      expect(bridge.money.voids, hasLength(2));
      expect(bridge.money.voids.last[#lines], oneLatte);
    });

    testWidgets('picks changed fast: the button waits for the new amount', (
      tester,
    ) async {
      final bridge = await open(tester);
      await choose(tester, 'void.reason_mistake');
      final slow = bridge.money.dueAnswer = Completer<void>();
      stepper(tester, 'li-cake').onChanged(0);
      await tester.pump();
      stepper(tester, 'li-latte').onChanged(1);
      await tester.pump();
      expect(waiting(tester), isTrue);
      await tester.tap(confirm());
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await _frames(tester);
      expect(bridge.money.voids, isEmpty);
      slow.complete();
      await _frames(tester);
      expect(waiting(tester), isFalse);
      await tester.tap(confirm());
      await _frames(tester);
      final v = bridge.money.voids.single;
      expect(v[#lines], oneLatte);
      expect(v[#legs], const [MoneyLeg(method: 'cash', amountMinor: 6500)]);
    });

    testWidgets('part of it went elsewhere: the picks are cut, never widened', (
      tester,
    ) async {
      final bridge = await open(
        tester,
        then: (t) async {
          stepper(t, 'li-cake').onChanged(0);
          await _frames(t);
        },
        set: (b) => b.money.refuse = changed,
      );
      final (latte, share) = bridge.money.lines.first;
      bridge.money.lines = [
        (
          VoidableLineView(
            orderItemId: latte.orderItemId,
            name: latte.name,
            soldQty: 2,
            leftQty: 1,
          ),
          share,
        ),
        bridge.money.lines.last,
      ];
      await press(tester);
      expect(stepper(tester, 'li-latte').value, 1);
      expect(stepper(tester, 'li-cake').value, 0);
      await tester.tap(confirm());
      await _frames(tester);
      expect(bridge.money.voids.last[#lines], oneLatte);
    });

    for (final arabic in [false, true]) {
      testWidgets('what was picked is gone: nothing is picked, and it is said, '
          'arabic $arabic', (tester) async {
        final w = arabic ? _ar : _en;
        final bridge = await open(
          tester,
          arabic: arabic,
          then: keepOne,
          set: (b) => b.money.refuse = changed,
        );
        final (latte, share) = bridge.money.lines.first;
        bridge.money.lines = [
          (
            VoidableLineView(
              orderItemId: latte.orderItemId,
              name: latte.name,
              soldQty: 2,
              leftQty: 0,
            ),
            share,
          ),
          bridge.money.lines.last,
        ];
        await press(tester, arabic: arabic);
        expect(stepper(tester, 'li-cake').value, 0);
        expect(label(tester), w['void.confirm_items']);
        expect(find.text(w['giveback.picks_gone']!), findsOneWidget);
        await tester.tap(confirm());
        await _frames(tester);
        expect(find.text(w['giveback.pick_items']!), findsOneWidget);
        expect(bridge.money.voids, hasLength(1));
        expect(bridge.wholeVoids, isEmpty);
      });
    }

    // The one way a button that named items comes to name the sale: said, and
    // only a press on the new words sends it.
    for (final arabic in [false, true]) {
      testWidgets('the rest went elsewhere: what was picked is now the whole '
          'sale, arabic $arabic', (tester) async {
        final w = arabic ? _ar : _en;
        final bridge = await open(
          tester,
          arabic: arabic,
          then: keepOne,
          set: (b) => b.money
            ..tipMinor = 500
            ..refuse = changed,
        );
        final (latte, share) = bridge.money.lines.first;
        final (cake, cakeShare) = bridge.money.lines.last;
        VoidableLineView left(VoidableLineView l, int qty) => VoidableLineView(
          orderItemId: l.orderItemId,
          name: l.name,
          soldQty: l.soldQty,
          leftQty: qty,
        );
        bridge.money
          ..lines = [(left(latte, 1), share), (left(cake, 0), cakeShare)]
          ..totalMinor = 6500;
        final slow = bridge.money.dueAnswer = Completer<void>();
        await press(tester, arabic: arabic);
        expect(bridge.money.voids.single[#lines], oneLatte);
        expect(label(tester), w['history.void_sale']);
        expect(find.text(w['giveback.now_whole']!), findsOneWidget);
        // Not before its amount is known, and not by the press before.
        await tester.tap(confirm());
        await _frames(tester);
        slow.complete();
        await _frames(tester);
        expect(bridge.money.voids, hasLength(1));
        expect(
          tester
              .widget<MadarSummaryLine>(find.byKey(const ValueKey('void.due')))
              .minor,
          7000,
        );
        // A note written meanwhile does not take the reason away.
        await note(tester);
        expect(find.text(w['giveback.now_whole']!), findsOneWidget);
        _uncut(tester);
        await tester.tap(confirm());
        await _frames(tester);
        expect(bridge.money.voids, hasLength(2));
        final v = bridge.money.voids.last;
        expect(v[#lines], isNull);
        expect(v[#legs], const [MoneyLeg(method: 'cash', amountMinor: 7000)]);
      });
    }

    testWidgets('all of it is gone: said, and nothing more goes out', (
      tester,
    ) async {
      final bridge = await open(tester, set: (b) => b.money.refuse = changed);
      bridge.money.lines = [
        for (final (l, share) in bridge.money.lines)
          (
            VoidableLineView(
              orderItemId: l.orderItemId,
              name: l.name,
              soldQty: l.soldQty,
              leftQty: 0,
            ),
            share,
          ),
      ];
      await press(tester);
      expect(find.text(_en['giveback.nothing_left']!), findsOneWidget);
      await tester.tap(confirm());
      await _frames(tester);
      expect(find.text(_en['giveback.nothing_left']!), findsOneWidget);
      expect(bridge.money.voids, hasLength(1));
    });

    testWidgets('an amount that cannot be worked out can be asked for again', (
      tester,
    ) async {
      final bridge = await open(tester);
      await choose(tester, 'void.reason_mistake');
      bridge.money.noDue = true;
      await keepOne(tester);
      expect(waiting(tester), isFalse);
      expect(label(tester), _en['history.retry']);
      await tester.tap(confirm());
      await _frames(tester);
      expect(bridge.money.voids, isEmpty);
      expect(label(tester), _en['history.retry']);
      bridge.money.noDue = false;
      await tester.tap(confirm());
      await _frames(tester);
      expect(bridge.money.voids, isEmpty);
      expect(label(tester), 'Void 1 item');
      await tester.tap(confirm());
      await _frames(tester);
      expect(bridge.money.voids.single[#lines], oneLatte);
    });

    for (final refused in [false, true]) {
      testWidgets('the sheet put away while it is on its way: refused '
          '$refused', (tester) async {
        final bridge = await open(tester);
        final sent = bridge.money.sending = Completer<void>();
        if (refused) bridge.money.refuse = changed;
        await press(tester);
        // The X does nothing now; a tap beside the sheet still puts it away.
        final x = find.descendant(
          of: find.byType(MadarEnterKey),
          matching: find.byType(MadarHeaderAction),
        );
        await tester.ensureVisible(x);
        expect(tester.widget<MadarHeaderAction>(x).enabled, isFalse);
        await tester.tap(x);
        await _frames(tester);
        expect(confirm(), findsOneWidget);
        await tester.tapAt(const Offset(4, 4));
        await _frames(tester);
        expect(confirm(), findsNothing);
        sent.complete();
        await _frames(tester);
        expect(tester.takeException(), isNull);
        final toast = ProviderScope.containerOf(
          tester.element(find.byType(OrderHistoryScreen)),
        ).read(appToastProvider);
        expect(toast?.text, refused ? contains('changed') : isNull);
      });
    }

    // Never opened here and no connection: the whole sale, as always.
    testWidgets('a sale that cannot be read is voided whole', (tester) async {
      final bridge = await open(
        tester,
        name: 'void-unread',
        set: (b) => b.money.unread = true,
      );
      expect(find.byType(MoneyGoesBack), findsNothing);
      await press(tester);
      expect(bridge.money.voids, isEmpty);
      expect(bridge.wholeVoids, ['mistake']);
    });
  });

  // A till that died after its void was allowed: the guest is asked about, and
  // the void goes on with the answer. Turned away from, nothing is voided.
  for (final (arabic, answer) in [
    (false, true),
    (false, false),
    (true, null),
  ]) {
    testWidgets('a void another till never confirmed asks: $answer', (
      tester,
    ) async {
      const words = "Till 2 hasn't confirmed it. Did the guest get it back?";
      final bridge = _FakeBridge(refunded: false, arabic: arabic)
        ..unconfirmed = words;
      String w(String key) => (arabic ? _ar : _en)[key]!;
      await _shoot(
        tester,
        screen: const OrderHistoryScreen(),
        bridge: bridge,
        size: _ipad,
        theme: MadarTheme.light(),
        name: 'ipad-void-unconfirmed-$answer',
        then: (t) async {
          Future<void> frames() async {
            await t.pump();
            await t.pump(const Duration(milliseconds: 600));
            await t.pump(const Duration(milliseconds: 600));
          }

          await _open(t, 1042);
          await t.tap(find.widgetWithText(MadarButton, w('history.void_sale')));
          await frames();
          await t.tap(find.text(w('void.reason_mistake')));
          await frames();
          await t.tap(find.byKey(const ValueKey('void.confirm')));
          await frames();
          expect(find.text(words), findsOneWidget);
        },
      );
      if (answer == null) {
        Navigator.of(tester.element(find.text(words))).pop();
      } else {
        final key = answer ? 'hub.void_yes_back' : 'hub.void_not_back';
        await tester.tap(find.text(w(key)));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(words), findsNothing);
      expect(bridge.voids, [
        'void mistake',
        if (answer != null) ...['back: $answer', 'void mistake'],
      ]);
    });
  }

  testWidgets('a queued sale can be voided and refunded', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-queued',
      then: (t) async {
        // The queued row has no number; its pill is the handle.
        await t.tap(find.text('Queued'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      },
    );
    // Either one waits behind it.
    for (final label in ['Void sale', 'Refund']) {
      final b = tester.widget<MadarButton>(
        find.widgetWithText(MadarButton, label),
      );
      expect(b.enabled, isTrue, reason: label);
    }
    expect(find.text('Reprint'), findsNothing);
    // ...but it CAN be previewed: the core kept the receipt this till printed
    // on the sale's own row, so the teller can look at what they handed over.
    expect(find.text('Preview'), findsOneWidget);
  });

  testWidgets('a queued sale previews its receipt with NO network', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(online: false),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-queued-preview-offline',
      then: (t) async {
        await t.tap(find.text('Queued'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        await t.tap(find.text('Preview'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      },
    );
    // The sheet opened and drew the receipt — offline, from the device's own
    // ledger, through the same projection the printer is handed.
    expect(find.byType(ReceiptPaper), findsOneWidget);
  });

  testWidgets('a table bill paid offline hides Preview until it is sent', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(online: false, receiptKept: false),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-queued-bill-no-preview',
      then: (t) async {
        await t.tap(find.text('Queued'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      },
    );
    expect(find.text('Preview'), findsNothing);
    expect(find.text('Reprint'), findsNothing);
  });

  // Reprint prints on a tap and PREVIEWS on a long press. Its label is now a
  // hold-hint text; the hint must never take that long press.
  for (final (tag, size) in [('phone', _phone), ('ipad', _ipad)]) {
    for (final arabic in [false, true]) {
      final lang = arabic ? 'ar' : 'en';
      testWidgets('Reprint: a long press still previews ($tag-$lang)', (
        tester,
      ) async {
        final bridge = _FakeBridge(arabic: arabic);
        await _shoot(
          tester,
          screen: const OrderHistoryScreen(),
          bridge: bridge,
          size: size,
          theme: MadarTheme.light(),
          name: 'reprint-hold-$tag-$lang',
          then: (t) => _open(t, 1042),
        );
        final reprint = find.widgetWithText(
          MadarButton,
          bridge.trChecked('history.reprint'),
        );
        expect(reprint, findsOneWidget);
        expect(
          find.descendant(of: reprint, matching: find.byType(Tooltip)),
          findsNothing,
          reason: 'its label hints nothing: the long press is spoken for',
        );
        await tester.longPress(reprint);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byType(ReceiptPaper), findsOneWidget);
      });
    }
  }

  testWidgets('All, in the dark: every shift, dated, Load more', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderSearchScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.dark(),
      name: 'ipad-dark-all',
      then: (t) => _open(t, 989),
    );
    expect(find.text('All · \u2066318\u2069 found'), findsOneWidget);
    // The next-page row is the last in a lazy list: scroll it in.
    await tester.drag(
      find.byType(CustomScrollView).first,
      const Offset(0, -800),
    );
    await tester.pump();
    expect(find.text('Load more'), findsOneWidget);
    expect(find.textContaining('Sep 11'), findsWidgets);
    // Yesterday's sale is past the award window: no Add points.
    expect(find.text('Add points'), findsNothing);
  });

  testWidgets('All, offline: says so in words', (tester) async {
    await _shoot(
      tester,
      screen: const OrderSearchScreen(),
      bridge: _FakeBridge(online: false),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-all-offline',
    );
    expect(
      find.text('Searching past tills needs a connection.'),
      findsOneWidget,
    );
    expect(find.text('Try again'), findsOneWidget);
  });

  testWidgets('All: the offline notice follows the connection state', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderSearchScreen(),
      bridge: _FakeBridge(online: false),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-all-offline-flip',
      then: (t) async {
        const words = 'Searching past tills needs a connection.';
        expect(find.text(words), findsOneWidget);
        final c = ProviderScope.containerOf(
          t.element(find.byType(OrderSearchScreen)),
        );
        (c.read(tillConnectionProvider.notifier) as FixedTillConnection).set(
          kOnlineConnection.copyWith(reconnects: 1),
        );
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
        expect(find.text(words), findsNothing);
      },
    );
  });

  testWidgets('the Voided chip narrows the list', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-voided-chip',
      then: (t) async {
        await t.tap(find.widgetWithText(MadarChip, 'Voided'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      },
    );
    expect(_ref('#1039'), findsOneWidget);
    expect(_ref('#1042'), findsNothing);
  });

  testWidgets('Dine-in and Takeaway are separate chips now', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-takeaway-chip',
      then: (t) async {
        await t.tap(find.widgetWithText(MadarChip, 'Takeaway'));
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      },
    );
    // The counter sale, and the queued one that is also a counter sale.
    expect(_ref('#1041'), findsOneWidget);
    expect(find.text('Queued'), findsOneWidget);
    // Not the table's bill, and not the online order.
    expect(_ref('#1042'), findsNothing);
    expect(_ref('#D-118'), findsNothing);
  });

  testWidgets('search finds a sale by number, customer or amount', (
    tester,
  ) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(),
      size: _ipad,
      theme: MadarTheme.light(),
      name: 'ipad-search',
      then: (t) async {
        await t.enterText(find.byType(TextField), 'omar');
        await t.pump();
        await t.pump(const Duration(milliseconds: 400));
      },
    );
    expect(_ref('#1042'), findsOneWidget);
    expect(_ref('#1041'), findsNothing);
  });

  testWidgets('the phone in Arabic: the list, mirrored', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(arabic: true),
      size: _phone,
      theme: MadarTheme.light(),
      name: 'phone-ar',
    );
    expect(find.text('الطلبات'), findsOneWidget);
    expect(
      // "عدد المبيعات: 42", not "42 مبيعات" — Arabic has six plural forms
      // and `tr` carries no count to choose between them, so the count is
      // named rather than agreed with. See i18n.rs.
      // "عدد المبيعات: 42", not "42 مبيعات" — Arabic has six plural forms
      // and `tr` carries no count to choose between them, so the count is
      // named rather than agreed with. See i18n.rs.
      find.text(
        'هذه الوردية · عدد المبيعات: \u206642\u2069 · '
        '\u20666,230.00\u2069 ج.م',
      ),
      findsOneWidget,
    );
    // Figures stay LTR islands inside the Arabic row.
    expect(_ref('#1042'), findsOneWidget);
    // No sale is drawn beside the list on a phone.
    expect(find.byType(SalePanel), findsNothing);
  });

  testWidgets('the phone: a row pushes the sale', (tester) async {
    await _shoot(
      tester,
      screen: const OrderHistoryScreen(),
      bridge: _FakeBridge(arabic: true),
      size: _phone,
      theme: MadarTheme.light(),
      name: 'phone-ar-sale',
      then: (t) async {
        await _open(t, 1042);
        await t.pump(const Duration(milliseconds: 400));
      },
    );
    expect(find.byType(SaleScreen), findsOneWidget);
    expect(find.text('بيع \u2066#1042\u2069'), findsOneWidget);
    expect(find.text('إعادة طباعة'), findsOneWidget);
    expect(find.text('إبطال البيع'), findsOneWidget);
  });
}
