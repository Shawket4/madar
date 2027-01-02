// The drawer screens tell a failure from an empty result, the close count
// starts blank, and a just-closed till's Z report is its own report.

import 'package:app_core/app_core.dart';
import 'package:app_core/testing.dart';
import 'package:feature_checkout/feature_checkout.dart' show HubWay;
import 'package:feature_till/feature_till.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rust_bridge/rust_bridge.dart';

const _till = TillView(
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
);

TillReportView _report(int expected) => TillReportView(
  tellerName: 'Sara',
  openedAt: _till.openedAt,
  printedAt: _till.openedAt,
  isOpen: true,
  expectedCashMinor: expected,
  openingCashMinor: 85000,
  openingCashWasEdited: false,
  totalPaymentsMinor: 0,
  netPaymentsMinor: 0,
  voidedAmountMinor: 0,
  refundsIssuedMinor: 0,
  refundsIssuedCashMinor: 0,
  refundsIssuedCount: 0,
  cashInRefundedSalesMinor: 0,
  cashTipsMinor: 0,
  cashMovementsNetMinor: 0,
  cashInMinor: 0,
  cashOutMinor: 0,
  paymentLines: const [],
  cashMovements: const [],
  fromServer: true,
  reconciliation: const [],
  verification: 'server',
  spotViews: const [],
  byPerson: const [],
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

const _offline = MadarError.offline(detail: 'offline');

/// What the core answers for a figure the person may not see.
const _hidden = MadarError.forbidden(resource: 'till', action: 'spot.blind');

class _Bridge implements MadarBridge {
  bool failReport = false;
  bool blind = false;
  int reportReads = 0;
  bool failTills = false;
  bool failOrders = false;
  bool failMovements = false;
  final List<int> closes = [];

  /// The close preview, when the till took more than cash.
  CloseTillPreviewView? preview;

  /// What each close said about the other payment methods.
  final List<List<(String, String, int?)>> checks = [];

  /// How many times the open-till action reached the core.
  int opens = 0;

  /// The till is closed here, and the shop's main device says this to a new one.
  MadarError? hubSaysNo;

  /// The drawer's last close, as the core answers it; an error while this
  /// device has not looked at the branch's tills yet.
  Future<int?> Function() lastClose = () async => null;
  final List<String> reportsFor = [];
  final List<Symbol> statsReads = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #tillFiguresVisible) return !blind;
    final can = fakeCanInvocation(invocation, () => currentSession()?.role);
    if (can != null) return can;
    final name = invocation.memberName;
    if (name == #tillReport) reportReads += 1;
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
    final args = invocation.namedArguments;
    // Nobody here may fix a pay-out (an older server says nothing).
    if (name == #refreshPayoutFixes) return Future<bool>.value(false);
    if (name == #tr) return args[#key];
    if (name == #appRoute) {
      return hubSaysNo == null ? AppRoute.order : AppRoute.openTill;
    }
    if (name == #currentSession) return null;
    if (name == #deviceConfig) {
      return const DeviceConfigView(reconfiguring: false, configured: true);
    }
    // The one owner's sync read: this person's OWN open till, or none.
    if (name == #ownOpenTill) return hubSaysNo == null ? _till : null;
    if (hubSaysNo != null && (name == #currentTill || name == #refreshTill)) {
      return Future<TillView?>.value();
    }
    if (name == #currentTill || name == #refreshTill) {
      return Future<TillView?>.value(_till);
    }
    if (name == #tillReport) {
      // The core refuses an OPEN till's report without the grant.
      if (blind) return Future<TillReportView>.error(_hidden);
      return failReport
          ? Future<TillReportView>.error(_offline)
          : Future<TillReportView>.value(_report(100000));
    }
    if (name == #tillReportFor) {
      reportsFor.add(args[#tillId] as String);
      if (blind) return Future<TillReportView>.error(_hidden);
      return failReport
          ? Future<TillReportView>.error(_offline)
          : Future<TillReportView>.value(_report(100000));
    }
    if (name == #listTillOrders) {
      return Future<List<OrderSummaryView>>.value(const []);
    }
    if (name == #listOrdersForTill) {
      return failOrders
          ? Future<List<OrderSummaryView>>.error(_offline)
          : Future<List<OrderSummaryView>>.value(const []);
    }
    if (name == #tillStats || name == #tillStatsChecked) {
      statsReads.add(name);
      if (blind && name == #tillStatsChecked) {
        return Future<TillStatsView>.error(_hidden);
      }
      return Future<TillStatsView>.value(
        const TillStatsView(salesMinor: 62300, orderCount: 7),
      );
    }
    if (name == #listTills) {
      return failTills
          ? Future<List<TillSummaryView>>.error(_offline)
          : Future<List<TillSummaryView>>.value(const []);
    }
    if (name == #listCashMovements) {
      return failMovements
          ? Future<List<CashMovementView>>.error(_offline)
          : Future<List<CashMovementView>>.value(const []);
    }
    // What the open-till form reads while it primes.
    if (name == #suggestedOpeningCashMinor) return Future<int>.value(0);
    if (name == #openingCashCarryoverMinor) return lastClose();
    if (name == #checkTillElsewhere) {
      return Future<TillElsewhereView?>.value();
    }
    if (name == #openBillsNotice) {
      return Future<OpenBillsNoticeView?>.value();
    }
    if (name == #refreshConnectivity) return Future<bool>.value(true);
    if (name == #openTill) {
      opens += 1;
      if (hubSaysNo case final no?) return Future<OpenTillOutcome>.error(no);
      return Future<OpenTillOutcome>.value(
        const OpenTillOutcome(
          till: _till,
          verification: 'server',
          alreadyOpen: true,
        ),
      );
    }
    if (name == #closeTillPreview && preview != null) {
      return Future<CloseTillPreviewView>.value(preview);
    }
    if (name == #closeTill) {
      closes.add(args[#closingCashMinor] as int);
      checks.add([
        for (final r in args[#reconciliation] as List<ReconciliationInput>)
          (r.method, r.status, r.declaredAmountMinor),
      ]);
      return Future<CloseTillOutcomeView>.value(
        const CloseTillOutcomeView(queued: false, reconciliation: []),
      );
    }
    if (name == #listTills) return Future<List<TillView>>.value(const []);
    return null;
  }
}

Future<void> _settle() async {
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Bridge bridge;
  late ProviderContainer container;

  setUp(() {
    bridge = _Bridge();
    container = ProviderContainer(
      overrides: [bridgeProvider.overrideWithValue(bridge)],
    );
  });
  tearDown(() => container.dispose());

  // Owner report 2026-09-25: the form must never mint a second till. The
  // till here is open (the one owner, the shell, says so).
  group('the open-till form over an open till', () {
    test('submit never asks the core for a second till, and says so', () async {
      var said = 0;
      container
        ..listen(tillAlreadyOpenProvider, (_, _) => said += 1)
        ..listen(openTillProvider, (_, _) {});
      await _settle();
      expect(container.read(shellProvider).tillOpen, isTrue);
      await container.read(openTillProvider.notifier).submit(reason: '');
      expect(bridge.opens, 0, reason: 'nothing to open over an open till');
      expect(said, 1, reason: 'the chrome words "already open"');
    });
  });

  // A brand-new till: the form is on screen before the branch's tills are.
  group('the last close is read again once this device knows it', () {
    const noTill = MadarError.offline(detail: 'x');
    Future<int?> unknown() => Future.error(
      const MadarError.validation(field: 'opening_carryover', detail: 'x'),
    );

    test('a till that never closed is asked for no reason', () async {
      bridge
        ..hubSaysNo = noTill
        ..lastClose = unknown;
      container.listen(openTillProvider, (_, _) {});
      await _settle();
      final form = container.read(openTillProvider.notifier)..setAmount(50000);
      expect(container.read(openTillProvider).needsReason, isTrue);
      bridge.lastClose = () async => null;
      container.read(syncTickProvider.notifier).bump();
      await _settle();
      expect(container.read(openTillProvider).needsReason, isFalse);
      expect(container.read(openTillProvider).openingMinor, 50000);
      await form.submit(reason: '');
      expect(bridge.opens, 1);
    });

    test('Open looks too, when nothing told the form', () async {
      bridge
        ..hubSaysNo = noTill
        ..lastClose = unknown;
      container.listen(openTillProvider, (_, _) {});
      await _settle();
      bridge.lastClose = () async => null;
      await container.read(openTillProvider.notifier).submit(reason: '');
      expect(bridge.opens, 1);
    });

    test('a till with a last close is asked as before', () async {
      bridge
        ..hubSaysNo = noTill
        ..lastClose = unknown;
      container.listen(openTillProvider, (_, _) {});
      await _settle();
      final form = container.read(openTillProvider.notifier)..setAmount(50000);
      // Still not known: asked, as before.
      await form.submit(reason: '');
      expect(bridge.opens, 0);
      bridge.lastClose = () async => 48000;
      container.read(syncTickProvider.notifier).bump();
      await _settle();
      expect(container.read(openTillProvider).needsReason, isTrue);
      await form.submit(reason: '');
      expect(bridge.opens, 0);
      await form.submit(reason: 'why');
      expect(bridge.opens, 1);
    });
  });

  // A dead end once: "You already have a till open", with nothing to do about it.
  test('a refusal of the main device is kept with its way on, until the next '
      'try', () async {
    bridge.hubSaysNo = const MadarError.forbidden(
      resource: 'HUB_TILL_OPEN',
      action: 'You already have a till open',
    );
    container.listen(openTillProvider, (_, _) {});
    await _settle();
    final form = container.read(openTillProvider.notifier);
    await form.submit(reason: 'why');
    expect(bridge.opens, 1);
    final said = container.read(openTillProvider).hubCode;
    expect(said, 'HUB_TILL_OPEN');
    expect(HubWay.of(said), HubWay.closeOtherTill);
    // Any other refusal has no button of this kind.
    bridge.hubSaysNo = const MadarError.offline(detail: 'x');
    await form.submit(reason: 'why');
    expect(container.read(openTillProvider).hubCode, isNull);
  });

  group('close shift', () {
    test(
      'the count starts blank: no difference, no reason, no close',
      () async {
        container.listen(closeTillProvider, (_, _) {});
        await _settle();
        final s = container.read(closeTillProvider);
        expect(s.report?.expectedCashMinor, 100000);
        expect(s.countedMinor, isNull);
        expect(s.needsReason, isFalse);
        expect(s.canClose, isFalse);

        final notifier = container.read(closeTillProvider.notifier);
        expect(await notifier.close(note: 'reason'), isFalse);
        expect(bridge.closes, isEmpty, reason: 'nothing counted, nothing sent');
        expect(
          container.read(closeTillProvider).error,
          const UiText.key('till.count_required'),
        );
      },
    );

    test(
      'without the grant the count is blind: no figures read, closes on the count',
      () async {
        bridge.blind = true;
        container.listen(closeTillProvider, (_, _) {});
        await _settle();
        final s = container.read(closeTillProvider);
        expect(s.blind, isTrue);
        expect(s.report, isNull, reason: 'the expected drawer is never read');
        expect(bridge.reportReads, 0);
        final notifier = container.read(closeTillProvider.notifier)
          ..setCounted(90000);
        expect(container.read(closeTillProvider).needsReason, isFalse);
        expect(container.read(closeTillProvider).canClose, isTrue);
        expect(await notifier.close(note: ''), isTrue);
        expect(bridge.closes, [90000]);
      },
    );

    for (final (typed, sent) in [
      ([5000], [('card', 'counted', 5000)]),
      ([0], [('card', 'counted', 0)]),
      ([5000, null], <(String, String, int?)>[]),
    ]) {
      test('blind: a card typed as $typed is sent as $sent', () async {
        bridge
          ..blind = true
          ..preview = const CloseTillPreviewView(
            till: _till,
            expectedCashMinor: 0,
            methods: [
              CloseTillMethodView(
                method: 'card',
                label: 'Card',
                isCash: false,
                systemTotalMinor: 0,
                orderCount: 0,
              ),
            ],
            fromServer: true,
            figuresHidden: true,
          );
        container.listen(closeTillProvider, (_, _) {});
        await _settle();
        final notifier = container.read(closeTillProvider.notifier)
          ..setCounted(90000);
        for (final minor in typed) {
          notifier.countMethod('card', minor);
        }
        expect(await notifier.close(note: ''), isTrue);
        expect(bridge.checks.single, sent);
      });
    }

    test('an off count asks for the CLOSING reason, then closes', () async {
      container.listen(closeTillProvider, (_, _) {});
      await _settle();
      final notifier = container.read(closeTillProvider.notifier)
        ..setCounted(90000);
      expect(container.read(closeTillProvider).needsReason, isTrue);
      expect(await notifier.close(note: ' '), isFalse);
      expect(
        container.read(closeTillProvider).error,
        const UiText.key('till.closing_reason_required'),
      );
      expect(await notifier.close(note: 'change for the bakery'), isTrue);
      expect(bridge.closes, [90000]);
      expect(container.read(closeTillProvider).closedTillId, 'sh-1');
    });

    test('what was said of a press goes once the answer changes', () async {
      container.listen(closeTillProvider, (_, _) {});
      await _settle();
      final notifier = container.read(closeTillProvider.notifier)
        ..setCounted(90000);
      UiText? said() => container.read(closeTillProvider).error;
      for (final (what, change) in [
        ('the count', () => notifier.setCounted(90100)),
        ('the reason', notifier.changed),
        ('a method', () => notifier.markChecked('card')),
      ]) {
        await notifier.close(note: '');
        expect(said(), isNotNull, reason: what);
        change();
        expect(said(), isNull, reason: what);
      }
    });

    test('a report that cannot be read is an error with a retry', () async {
      bridge.failReport = true;
      container.listen(closeTillProvider, (_, _) {});
      await _settle();
      expect(container.read(closeTillProvider).loadError, isNotNull);
      bridge.failReport = false;
      await container.read(closeTillProvider.notifier).retry();
      final s = container.read(closeTillProvider);
      expect(s.loadError, isNull);
      expect(s.report, isNotNull);
    });
  });

  // `till.cash_spot_check` widened (owner, 2026-09-19): it is "may see this
  // till's money figures", so the Till tab's shift totals go with the report.
  group('the till tab without till.cash_spot_check', () {
    test('asks for no shift aggregate at all', () async {
      bridge.blind = true;
      container.listen(tillProvider, (_, _) {});
      await _settle();
      final s = container.read(tillProvider);
      expect(s.report, isNull, reason: 'the drawer figures are refused');
      expect(s.stats, isNull, reason: 'and the shift totals are not asked for');
      expect(
        bridge.statsReads,
        isEmpty,
        reason: 'the tab does not even call the checked totals',
      );
      expect(
        container.read(shellProvider).till,
        isNotNull,
        reason: 'the drawer itself still shows',
      );
    });

    test('with the grant the totals are there as before', () async {
      container.listen(tillProvider, (_, _) {});
      await _settle();
      final s = container.read(tillProvider);
      expect(s.report?.expectedCashMinor, 100000);
      expect(s.stats?.orderCount, 7);
      expect(bridge.statsReads, [#tillStatsChecked]);
    });

    test('the close screen shows no sales count either', () async {
      bridge.blind = true;
      container.listen(closeTillProvider, (_, _) {});
      await _settle();
      final s = container.read(closeTillProvider);
      expect(s.blind, isTrue);
      expect(s.orderCount, isNull, reason: 'an order count is an aggregate');
      expect(bridge.statsReads, isEmpty);
    });

    test(
      'the live report sheet shows the hidden panel, not an error',
      () async {
        bridge.blind = true;
        const request = TillReportRequest();
        container.listen(tillReportProvider(request), (_, _) {});
        await _settle();
        final s = container.read(tillReportProvider(request));
        expect(s.figuresHidden, isTrue);
        expect(s.loadError, isNull, reason: 'hidden is not a failure');
        expect(s.report, isNull);
      },
    );
  });

  test(
    'the closed shift Z sheet reads that shift, and says when it cannot',
    () async {
      const request = TillReportRequest(tillId: 'sh-1');
      bridge.failReport = true;
      container.listen(tillReportProvider(request), (_, _) {});
      await _settle();
      expect(bridge.reportsFor, ['sh-1']);
      expect(container.read(tillReportProvider(request)).loadError, isNotNull);
      bridge.failReport = false;
      container.read(tillReportProvider(request).notifier).retry();
      await _settle();
      expect(container.read(tillReportProvider(request)).report, isNotNull);
    },
  );

  test(
    'past shifts: a failed list and failed orders are errors, not empty',
    () async {
      bridge
        ..failTills = true
        ..failOrders = true;
      container.listen(tillHistoryProvider, (_, _) {});
      await _settle();
      expect(container.read(tillHistoryProvider).loadError, isNotNull);
      await container
          .read(tillHistoryProvider.notifier)
          .toggleTillOrders('sh-0');
      final s = container.read(tillHistoryProvider);
      expect(s.ordersErrors['sh-0'], isNotNull);
      expect(s.ordersByTill.containsKey('sh-0'), isFalse);
    },
  );

  test('cash movements that cannot be read are an error', () async {
    bridge.failMovements = true;
    container.listen(cashMovementsProvider, (_, _) {});
    await _settle();
    expect(container.read(cashMovementsProvider).loadError, isNotNull);
  });
}
