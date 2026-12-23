/// Settings › Stock and suppliers, as data (web `features/settings/stock/
/// rules.ts`): the company-wide count and transfer rules and the one PUT a
/// Save sends, the purchasing rules, and a payment term as it is typed.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:flutter/foundation.dart' show mapEquals;

/// Percent on screen, basis points on the wire.
double bpToPct(int bp) => bp / 100;
int pctToBp(double pct) => (pct * 100).round();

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
  final int markupBp;
  final int overdueHours;

  /// Sending place to its own markup; a place that isn't here uses the
  /// business's.
  final Map<String, int> markups;

  CountRules copyWith({
    double? tolerancePct,
    TransferRule? rule,
    int? Function()? approveOver,
    bool? partialReceive,
    bool? differenceReview,
    TransferPricing? pricing,
    int? markupBp,
    int? overdueHours,
    Map<String, int>? markups,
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
/// null = nothing changed. [places] = every sending place: their markups go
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
    transferMarkupBp: changed(saved.markupBp, next.markupBp),
    transferOverdueHours: changed(saved.overdueHours, next.overdueHours),
    transferLocationMarkups: mapEquals(saved.markups, next.markups)
        ? null
        : [
            for (final id in places)
              LocationMarkupInput(
                branchId: id,
                markupBp: next.markups[id],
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
  final int toleranceBp;
  final bool matchBlocks;

  PurchasingRules copyWith({
    int? Function()? approveOver,
    BillControl? billControl,
    int? toleranceBp,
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
    billPriceToleranceBp: toleranceBp,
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
  final int? percentBp;
  final int? amount;
  final DueMode mode;
  final int days;
  final int dayOfMonth;

  TermLineDraft copyWith({
    TermLineKind? kind,
    int? Function()? percentBp,
    int? Function()? amount,
    DueMode? mode,
    int? days,
    int? dayOfMonth,
  }) => TermLineDraft(
    kind: kind ?? this.kind,
    percentBp: percentBp == null ? this.percentBp : percentBp(),
    amount: amount == null ? this.amount : amount(),
    mode: mode ?? this.mode,
    days: days ?? this.days,
    dayOfMonth: dayOfMonth ?? this.dayOfMonth,
  );

  /// It says how much. The last line never needs to: it takes the rest.
  bool get hasShare =>
      kind == TermLineKind.percent ? percentBp != null : (amount ?? 0) > 0;
}

/// The wire lines of the form. The last one takes the rest: a percent line
/// holding what the others leave.
List<PaymentTermLineInput> termLines(List<TermLineDraft> lines) {
  final others = lines
      .take(lines.length - 1)
      .where((l) => l.kind == TermLineKind.percent)
      .fold(0, (sum, l) => sum + (l.percentBp ?? 0));
  final rest = others > 10000 ? 0 : 10000 - others;
  return [
    for (final (i, l) in lines.indexed)
      PaymentTermLineInput(
        kind: i == lines.length - 1 ? TermLineKind.percent : l.kind,
        percentBp: i == lines.length - 1
            ? rest
            : l.kind == TermLineKind.percent
            ? l.percentBp
            : null,
        amount: i == lines.length - 1 || l.kind == TermLineKind.percent
            ? null
            : l.amount,
        dueMode: l.mode,
        days: l.mode == DueMode.dayOfNextMonth ? 0 : l.days,
        dayOfMonth: l.mode == DueMode.dayOfNextMonth ? l.dayOfMonth : null,
      ),
  ];
}
