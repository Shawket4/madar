/// Settings › Stock and suppliers, as data (web `features/settings/stock/
/// rules.ts`): the company-wide count and transfer rules and the one PUT a
/// Save sends, the purchasing rules, and a payment term as it is typed.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_kit/dashboard_kit.dart' show dashWhole;
import 'package:flutter/foundation.dart' show mapEquals;

/// Percent on screen, basis points on the wire.
double bpToPct(num bp) => bp / 100;
num pctToBp(double pct) => dashWhole(pct * 100)!;

// The drafts below hold a number its box could not read as NaN, and Save is
// refused while there is one (`readable`).

class CountRules {
  const CountRules({
    required this.tolerancePct,
    required this.rule,
    required this.approveOver,
    required this.partialReceive,
    required this.differenceReview,
    required this.pricing,
    required this.markupBp,
    required this.overdueHours,
    required this.markups,
  });

  factory CountRules.of(OrgInventorySettings s) => CountRules(
    tolerancePct: s.stocktakeVarianceThresholdPct,
    rule: s.transferRule ?? TransferRule.open,
    approveOver: s.transferApproveOver,
    partialReceive: s.transferPartialReceive ?? false,
    differenceReview: s.transferDifferenceReview ?? false,
    pricing: s.transferPricing ?? TransferPricing.cost,
    markupBp: s.transferMarkupBp ?? 0,
    overdueHours: s.transferOverdueHours ?? 24,
    markups: {
      for (final m in s.transferLocationMarkups ?? const <LocationMarkup>[])
        m.branchId: ?m.markupBp,
    },
  );

  final double tolerancePct;
  final TransferRule rule;

  /// Piastres; null = no limit.
  final int? approveOver;
  final bool partialReceive;
  final bool differenceReview;
  final TransferPricing pricing;
  final num markupBp;
  final num overdueHours;

  /// Sending place to its own markup; a place that isn't here uses the
  /// business's.
  final Map<String, num> markups;

  bool get markupsReadable =>
      markupBp.isFinite && markups.values.every((bp) => bp.isFinite);
  bool get readable =>
      tolerancePct.isFinite && overdueHours.isFinite && markupsReadable;

  CountRules copyWith({
    double? tolerancePct,
    TransferRule? rule,
    int? Function()? approveOver,
    bool? partialReceive,
    bool? differenceReview,
    TransferPricing? pricing,
    num? markupBp,
    num? overdueHours,
    Map<String, num>? markups,
  }) => CountRules(
    tolerancePct: tolerancePct ?? this.tolerancePct,
    rule: rule ?? this.rule,
    approveOver: approveOver == null ? this.approveOver : approveOver(),
    partialReceive: partialReceive ?? this.partialReceive,
    differenceReview: differenceReview ?? this.differenceReview,
    pricing: pricing ?? this.pricing,
    markupBp: markupBp ?? this.markupBp,
    overdueHours: overdueHours ?? this.overdueHours,
    markups: markups ?? this.markups,
  );
}

/// The changed fields plus the count tolerance, which the PUT always asks for;
/// null = nothing changed. [next] is [CountRules.readable]. [places] = every sending place: their markups go
/// together.
UpdateInventorySettingsRequest? countPatch(
  CountRules saved,
  CountRules next,
  List<String> places,
) {
  T? changed<T extends Object>(T? was, T? now) => was == now ? null : now;
  final body = UpdateInventorySettingsRequest(
    stocktakeVarianceThresholdPct: next.tolerancePct,
    transferRule: changed(saved.rule, next.rule),
    transferApproveOver: changed(saved.approveOver, next.approveOver),
    transferPartialReceive: changed(saved.partialReceive, next.partialReceive),
    transferDifferenceReview: changed(
      saved.differenceReview,
      next.differenceReview,
    ),
    transferPricing: changed(saved.pricing, next.pricing),
    transferMarkupBp: changed(saved.markupBp, next.markupBp)?.toInt(),
    transferOverdueHours: changed(
      saved.overdueHours,
      next.overdueHours,
    )?.toInt(),
    transferLocationMarkups: mapEquals(saved.markups, next.markups)
        ? null
        : [
            for (final id in places)
              LocationMarkupInput(
                branchId: id,
                markupBp: next.markups[id]?.toInt(),
                explicitNulls: {if (next.markups[id] == null) 'markup_bp'},
              ),
          ],
    // Clearing the limit says null out loud; absent means unchanged.
    explicitNulls: {
      if (saved.approveOver != null && next.approveOver == null)
        'transfer_approve_over',
    },
  );
  final only = body.toJson().keys.length == 1;
  return only && saved.tolerancePct == next.tolerancePct ? null : body;
}

/// The purchasing rules as one body: the PUT takes them all.
class PurchasingRules {
  const PurchasingRules({
    required this.approveOver,
    required this.billControl,
    required this.toleranceBp,
    required this.matchBlocks,
  });

  factory PurchasingRules.of(PurchasingSettings s) => PurchasingRules(
    approveOver: s.poApproveOver,
    billControl: s.billControl,
    toleranceBp: s.billPriceToleranceBp,
    matchBlocks: s.billMatchBlocks,
  );

  /// Piastres; null = no limit.
  final int? approveOver;
  final BillControl billControl;
  final num toleranceBp;
  final bool matchBlocks;

  PurchasingRules copyWith({
    int? Function()? approveOver,
    BillControl? billControl,
    num? toleranceBp,
    bool? matchBlocks,
  }) => PurchasingRules(
    approveOver: approveOver == null ? this.approveOver : approveOver(),
    billControl: billControl ?? this.billControl,
    toleranceBp: toleranceBp ?? this.toleranceBp,
    matchBlocks: matchBlocks ?? this.matchBlocks,
  );

  UpdatePurchasingSettings toBody() => UpdatePurchasingSettings(
    poApproveOver: approveOver,
    billControl: billControl,
    billPriceToleranceBp: toleranceBp.toInt(),
    billMatchBlocks: matchBlocks,
    explicitNulls: {if (approveOver == null) 'po_approve_over'},
  );

  @override
  bool operator ==(Object other) =>
      other is PurchasingRules &&
      other.approveOver == approveOver &&
      other.billControl == billControl &&
      other.toleranceBp == toleranceBp &&
      other.matchBlocks == matchBlocks;

  @override
  int get hashCode =>
      Object.hash(approveOver, billControl, toleranceBp, matchBlocks);
}

/// One instalment as it is typed.
class TermLineDraft {
  const TermLineDraft({
    this.kind = TermLineKind.percent,
    this.percentBp = 10000,
    this.amount,
    this.mode = DueMode.daysAfter,
    this.days = 30,
    this.dayOfMonth = 10,
  });

  factory TermLineDraft.of(PaymentTermLine l) => TermLineDraft(
    kind: l.kind,
    percentBp: l.percentBp,
    amount: l.amount,
    mode: l.dueMode,
    days: l.days,
    dayOfMonth: l.dayOfMonth ?? 10,
  );

  final TermLineKind kind;
  final num? percentBp;
  final int? amount;
  final DueMode mode;
  final num days;
  final num dayOfMonth;

  TermLineDraft copyWith({
    TermLineKind? kind,
    num? Function()? percentBp,
    int? Function()? amount,
    DueMode? mode,
    num? days,
    num? dayOfMonth,
  }) => TermLineDraft(
    kind: kind ?? this.kind,
    percentBp: percentBp == null ? this.percentBp : percentBp(),
    amount: amount == null ? this.amount : amount(),
    mode: mode ?? this.mode,
    days: days ?? this.days,
    dayOfMonth: dayOfMonth ?? this.dayOfMonth,
  );

  /// It says how much. The last line never needs to: it takes the rest.
  bool get hasShare => kind == TermLineKind.percent
      ? percentBp?.isFinite ?? false
      : (amount ?? 0) > 0;

  /// It says when it falls due.
  bool get hasDue =>
      (mode == DueMode.dayOfNextMonth ? dayOfMonth : days).isFinite;
}

/// The wire lines of the form. The last one takes the rest: a percent line
/// holding what the others leave.
List<PaymentTermLineInput> termLines(List<TermLineDraft> lines) {
  final others = lines
      .take(lines.length - 1)
      .where((l) => l.kind == TermLineKind.percent)
      .fold(0, (sum, l) => sum + (l.percentBp ?? 0).toInt());
  final rest = others > 10000 ? 0 : 10000 - others;
  return [
    for (final (i, l) in lines.indexed)
      PaymentTermLineInput(
        kind: i == lines.length - 1 ? TermLineKind.percent : l.kind,
        percentBp: i == lines.length - 1
            ? rest
            : l.kind == TermLineKind.percent
            ? l.percentBp?.toInt()
            : null,
        amount: i == lines.length - 1 || l.kind == TermLineKind.percent
            ? null
            : l.amount,
        dueMode: l.mode,
        days: l.mode == DueMode.dayOfNextMonth ? 0 : l.days.toInt(),
        dayOfMonth: l.mode == DueMode.dayOfNextMonth
            ? l.dayOfMonth.toInt()
            : null,
      ),
  ];
}
