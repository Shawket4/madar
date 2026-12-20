/// Riders (web `features/riders`): the reads, the invalidation and what the
/// page works out itself.
///
/// What a rider earns and whether they see their past orders is said at
/// three levels, the narrowest wins: the business, a branch, one rider. A
/// level that says nothing leaves it to the one above.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show PayKind, PayRule, RiderReportRow, RiderRow, RiderRules, RiderRulesView;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

abstract final class RidersPaths {
  static const String riders = '/riders';
  static const String rules = '/riders/rules';
  static const String report = '/riders/report';
}

/// `GET /riders`.
final ridersProvider = FutureProvider.autoDispose<List<RiderRow>>((ref) {
  ref.webCache();
  ref.watch(realtimeEpochProvider(RidersPaths.riders));
  return ref.watch(apiProvider).riders.listRiders();
});

/// `GET /riders/rules`.
final riderRulesProvider = FutureProvider.autoDispose<RiderRulesView>((ref) {
  ref.webCache();
  ref.watch(realtimeEpochProvider(RidersPaths.rules));
  return ref.watch(apiProvider).riders.getRiderRules();
});

typedef RiderReportKey = ({String from, String to, String? branchId});

/// `GET /riders/report`: days, both included.
final riderReportProvider = FutureProvider.autoDispose
    .family<List<RiderReportRow>, RiderReportKey>((ref, k) {
      ref.webCache();
      ref.watch(realtimeEpochProvider(RidersPaths.report));
      return ref
          .watch(apiProvider)
          .riders
          .riderReport(from: k.from, to: k.to, branchId: k.branchId);
    });

/// Every `/riders*` read.
void invalidateRiders(RealtimeBus bus) =>
    bus.invalidate(const [RidersPaths.riders]);

/// What a level says about pay.
enum PayChoice { inherit, fixed, percent }

/// The rules form's values. [amount] is pounds for a fixed pay and per cent
/// for a share; piastres and basis points are both hundredths of it.
class RulesDraft {
  const RulesDraft({
    this.pay = PayChoice.inherit,
    this.amount,
    this.showHistory,
  });

  factory RulesDraft.of(RiderRules? r) {
    final pay = r?.pay;
    return RulesDraft(
      pay: pay == null
          ? PayChoice.inherit
          : pay.kind == PayKind.percent
          ? PayChoice.percent
          : PayChoice.fixed,
      amount: pay == null ? null : pay.value / 100,
      showHistory: r?.showHistory,
    );
  }

  final PayChoice pay;
  final double? amount;

  /// Null: this level leaves it to the one above.
  final bool? showHistory;

  /// The server's ceiling for a fixed amount, in pounds.
  static const int maxFixed = 10000;

  bool get valid {
    if (pay == PayChoice.inherit) return true;
    final a = amount;
    return a != null &&
        !a.isNaN &&
        a >= 0 &&
        a <= (pay == PayChoice.percent ? 100 : maxFixed);
  }

  RulesDraft withPay(PayChoice v) =>
      RulesDraft(pay: v, showHistory: showHistory);
  RulesDraft withAmount(double? v) =>
      RulesDraft(pay: pay, amount: v, showHistory: showHistory);
  RulesDraft withHistory({required bool? show}) =>
      RulesDraft(pay: pay, amount: amount, showHistory: show);

  /// The body; only of a [valid] draft.
  RiderRules toRules() => RiderRules(
    pay: pay == PayChoice.inherit
        ? null
        : PayRule(
            kind: pay == PayChoice.percent ? PayKind.percent : PayKind.fixed,
            value: (amount! * 100).round(),
          ),
    showHistory: showHistory,
  );

  @override
  bool operator ==(Object other) =>
      other is RulesDraft &&
      other.pay == pay &&
      other.showHistory == showHistory &&
      (pay == PayChoice.inherit || other.amount == amount);

  @override
  int get hashCode =>
      Object.hash(pay, showHistory, pay == PayChoice.inherit ? null : amount);
}

/// "EGP 20.00 an order", "50% of the delivery fee"; null when nothing is said.
String? payWords(Translator t, DashFormat fmt, PayRule? pay) => pay == null
    ? null
    : pay.kind == PayKind.percent
    ? t(
        'riders.payPercentWords',
        args: {'percent': fmt.fmtPercent(pay.value / 10000)},
      )
    : t('riders.payFixedWords', args: {'amount': fmt.fmtMoney(pay.value)});

/// A form's state, replaced whole (no `setState`).
class RidersCell<T> extends Notifier<T> {
  RidersCell(this._init);

  final T Function() _init;

  @override
  T build() => _init();

  void set(T value) => state = value;
}
