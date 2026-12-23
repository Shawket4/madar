/// Release D: the Transfers section of Inventory settings. The org's
/// transfer rule (Open / Request and accept), the approval limit, partial
/// receipts, the difference review, pricing (at cost / cost + markup, the
/// org markup and a markup per sending place) and the overdue hours.
///
/// Save sends only the transfer fields that changed, plus the current
/// `stocktake_variance_threshold_pct` (the PUT requires it). Markups are
/// basis points on the wire (20% = 2000); money is piastres.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        LocationMarkupInput,
        OrgInventorySettings,
        TransferPricing,
        TransferRule,
        UpdateInventorySettingsRequest;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/inventory_data.dart';
import '../shared/inventory_lib.dart' show jsNumberString;
import '../transfers/transfers_data.dart'
    show TransferSwitches, transferSwitches;
import '../transfers/transfers_rules.dart' show kindGroup, kindRank;

/// Piastres as the pounds text a manager types ("500").
String piastresText(int? p) => p == null ? '' : jsNumberString(p / 100);

/// Pounds text as piastres; null when empty or unreadable (see [validMoney]).
int? piastresOf(String text) {
  final v = dashParseNumber(text);
  return v == null || text.trim().isEmpty ? null : egpToPiastres(v);
}

/// A percent as basis points (20 -> 2000); null when unreadable.
int? basisPoints(String text) {
  final v = dashParseNumber(text);
  return v == null || text.trim().isEmpty ? null : (v * 100).round();
}

/// Basis points as a percent text (2000 -> "20").
String percentText(int? bp) => bp == null ? '' : jsNumberString(bp / 100);

/// The changed transfer fields as a PUT body, `stocktake_variance_threshold_pct`
/// always present. [server] is what the server holds, the rest what is shown.
UpdateInventorySettingsRequest buildTransferSettingsPatch({
  required OrgInventorySettings server,
  required String rule,
  required String approveOver,
  required bool partial,
  required bool review,
  required String pricing,
  required String markup,
  required String overdue,
  required Map<String, String> locationMarkups,
}) {
  final was = transferSwitches(server);
  final approve = piastresOf(approveOver);
  final approveChanged = approve != was.approveOver;
  final bp = basisPoints(markup) ?? 0;
  final hours = int.tryParse(overdue.trim()) ?? was.overdueHours;
  final markups = server.transferLocationMarkups ?? const [];
  final changedMarkups = [
    for (final m in markups)
      if (basisPoints(locationMarkups[m.branchId] ?? '') != m.markupBp)
        (id: m.branchId, bp: basisPoints(locationMarkups[m.branchId] ?? '')),
  ];
  return UpdateInventorySettingsRequest(
    stocktakeVarianceThresholdPct: server.stocktakeVarianceThresholdPct,
    transferRule: rule == was.rule ? null : TransferRule.fromJson(rule),
    transferApproveOver: approveChanged ? approve : null,
    transferPartialReceive: partial == was.partialReceive ? null : partial,
    transferDifferenceReview: review == was.differenceReview ? null : review,
    transferPricing: pricing == was.pricing
        ? null
        : TransferPricing.fromJson(pricing),
    transferMarkupBp: bp == was.markupBp ? null : bp,
    transferOverdueHours: hours == was.overdueHours ? null : hours,
    transferLocationMarkups: changedMarkups.isEmpty
        ? null
        : [
            for (final m in changedMarkups)
              LocationMarkupInput(
                branchId: m.id,
                markupBp: m.bp,
                explicitNulls: m.bp == null ? const {'markup_bp'} : const {},
              ),
          ],
    // Clearing the limit says null out loud; absent means unchanged.
    explicitNulls: approveChanged && approve == null
        ? const {'transfer_approve_over'}
        : const {},
  );
}

class TransfersSettingsCard extends ConsumerStatefulWidget {
  const TransfersSettingsCard({
    required this.orgId,
    required this.server,
    this.canEdit = true,
    super.key,
  });

  final String orgId;

  /// What the server holds now.
  final OrgInventorySettings server;

  /// The owner's to change (`stock.rules.edit`); else it is read only.
  final bool canEdit;

  @override
  ConsumerState<TransfersSettingsCard> createState() =>
      _TransfersSettingsCardState();
}

class _TransfersSettingsCardState extends ConsumerState<TransfersSettingsCard> {
  // What was typed or toggled; null = the server's value.
  String? _rule;
  String? _approve;
  bool? _partial;
  bool? _review;
  String? _pricing;
  String? _markup;
  String? _overdue;
  final Map<String, String> _locations = {};
  bool _busy = false;

  TransferSwitches get _was => transferSwitches(widget.server);

  String get _ruleV => _rule ?? _was.rule;
  String get _approveV => _approve ?? piastresText(_was.approveOver);
  bool get _partialV => _partial ?? _was.partialReceive;
  bool get _reviewV => _review ?? _was.differenceReview;
  String get _pricingV => _pricing ?? _was.pricing;
  String get _markupV => _markup ?? percentText(_was.markupBp);
  String get _overdueV => _overdue ?? '${_was.overdueHours}';

  Map<String, String> get _locationsV => {
    for (final m in widget.server.transferLocationMarkups ?? const [])
      m.branchId: _locations[m.branchId] ?? percentText(m.markupBp),
  };

  bool get _validInputs {
    bool empty(String s) => s.trim().isEmpty;
    final approveOk = empty(_approveV) || (piastresOf(_approveV) ?? 0) > 0;
    final markupBp = basisPoints(_markupV);
    final markupOk = markupBp != null && markupBp >= 0 && markupBp <= 50000;
    final hours = int.tryParse(_overdueV.trim());
    final hoursOk = hours != null && hours >= 1 && hours <= 720;
    final locOk = _locationsV.values.every((v) {
      if (empty(v)) return true;
      final bp = basisPoints(v);
      return bp != null && bp >= 0 && bp <= 50000;
    });
    return approveOk && markupOk && hoursOk && locOk;
  }

  UpdateInventorySettingsRequest get _patch => buildTransferSettingsPatch(
    server: widget.server,
    rule: _ruleV,
    approveOver: _approveV,
    partial: _partialV,
    review: _reviewV,
    pricing: _pricingV,
    markup: _markupV,
    overdue: _overdueV,
    locationMarkups: _locationsV,
  );

  bool get _dirty {
    final p = _patch;
    return p.transferRule != null ||
        p.transferApproveOver != null ||
        p.explicitNulls.isNotEmpty ||
        p.transferPartialReceive != null ||
        p.transferDifferenceReview != null ||
        p.transferPricing != null ||
        p.transferMarkupBp != null ||
        p.transferOverdueHours != null ||
        p.transferLocationMarkups != null;
  }

  Future<void> _save() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider);
    final bus = ref.read(realtimeBusProvider);
    setState(() => _busy = true);
    try {
      await api.inventory.updateInventorySettings(
        orgId: widget.orgId,
        body: _patch,
      );
    } on Object catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        DashToast.error(context, errorMessage(e, t));
      }
      return;
    }
    bus.invalidate(inventoryPathFamilies);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _rule = _approve = _pricing = _markup = _overdue = null;
      _partial = _review = null;
      _locations.clear();
    });
    DashToast.success(context, t('inventory.settings.transfers.saved'));
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final muted = DashType.small.copyWith(color: c.textMuted);
    String k(String s) => t('inventory.settings.transfers.$s');
    Widget field(
      String key,
      String label,
      String value,
      ValueChanged<String> on, {
      String? suffix,
      String? hint,
    }) => DashFormField<String>(
      label: label,
      description: hint,
      builder: (context, invalid) => DashTextInput(
        key: ValueKey(key),
        value: value,
        enabled: widget.canEdit,
        semanticLabel: label,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        textDirection: TextDirection.ltr,
        trailing: suffix == null
            ? null
            : Text(
                suffix,
                style: DashType.body.copyWith(color: c.textSecondary),
              ),
        onChanged: (v) => setState(() => on(v)),
      ),
    );
    final markups = widget.server.transferLocationMarkups ?? const [];
    // Factories, then Warehouses, then Branches; by name inside each.
    final sortedMarkups = [...markups]
      ..sort((a, b) {
        final k = kindRank(a.kind.value).compareTo(kindRank(b.kind.value));
        return k != 0 ? k : a.branchName.compareTo(b.branchName);
      });
    return DashCard(
      key: const ValueKey('inv-settings-transfers'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          DashSectionHeader(
            icon: 'arrow-left-right',
            title: k('title'),
            description: k('subtitle'),
          ),
          const SizedBox(height: Space.xs),
          DashRadioGroup<String>(
            key: const ValueKey('inv-settings-transfer-rule'),
            label: k('rule'),
            value: _ruleV,
            enabled: widget.canEdit,
            options: [
              DashOption(value: 'open', label: k('ruleOpen')),
              DashOption(
                value: 'request_accept',
                label: k('ruleRequestAccept'),
              ),
            ],
            onChanged: (v) => setState(() => _rule = v),
          ),
          Text(
            _ruleV == 'open' ? k('ruleOpenHint') : k('ruleRequestAcceptHint'),
            style: muted,
          ),
          field(
            'inv-settings-approve-over',
            k('approveOver'),
            _approveV,
            (v) => _approve = v,
            hint: k('approveOverHint'),
          ),
          DashSwitchField(
            key: const ValueKey('inv-settings-partial'),
            value: _partialV,
            enabled: widget.canEdit,
            label: k('partialReceive'),
            description: k('partialReceiveHint'),
            onChanged: (v) => setState(() => _partial = v),
          ),
          DashSwitchField(
            key: const ValueKey('inv-settings-review'),
            value: _reviewV,
            enabled: widget.canEdit,
            label: k('differenceReview'),
            description: k('differenceReviewHint'),
            onChanged: (v) => setState(() => _review = v),
          ),
          DashRadioGroup<String>(
            key: const ValueKey('inv-settings-pricing'),
            label: k('pricing'),
            value: _pricingV,
            enabled: widget.canEdit,
            options: [
              DashOption(value: 'cost', label: k('pricingCost')),
              DashOption(value: 'cost_plus', label: k('pricingCostPlus')),
            ],
            onChanged: (v) => setState(() => _pricing = v),
          ),
          Text(k('pricingHint'), style: muted),
          if (_pricingV == 'cost_plus') ...[
            field(
              'inv-settings-markup',
              k('markup'),
              _markupV,
              (v) => _markup = v,
              suffix: '%',
            ),
            if (markups.isNotEmpty)
              Column(
                key: const ValueKey('inv-settings-location-markups'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  Text(
                    k('markupByLocation'),
                    style: DashType.bodyMedium.copyWith(color: c.textPrimary),
                  ),
                  for (final (i, m) in sortedMarkups.indexed) ...[
                    if (i == 0 ||
                        kindGroup(sortedMarkups[i - 1].kind.value) !=
                            kindGroup(m.kind.value))
                      Text(
                        t(
                          'inventory.transfers.group.${kindGroup(m.kind.value)}',
                        ),
                        key: ValueKey(
                          'inv-settings-group-${kindGroup(m.kind.value)}',
                        ),
                        style: muted,
                      ),
                    Row(
                      spacing: Space.md,
                      children: [
                        Expanded(child: Text(m.branchName)),
                        SizedBox(
                          width: Space.xxl * 5,
                          child: DashTextInput(
                            key: ValueKey('inv-settings-markup-${m.branchId}'),
                            value: _locationsV[m.branchId] ?? '',
                            enabled: widget.canEdit,
                            placeholder: k('markupFollowOrg'),
                            semanticLabel: m.branchName,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            textDirection: TextDirection.ltr,
                            trailing: Text('%', style: muted),
                            onChanged: (v) =>
                                setState(() => _locations[m.branchId] = v),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
          ],
          field(
            'inv-settings-overdue',
            k('overdueHours'),
            _overdueV,
            (v) => _overdue = v,
            suffix: k('hours'),
          ),
          if (widget.canEdit)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashButton(
                key: const ValueKey('inv-settings-transfers-save'),
                label: t('common.save'),
                loading: _busy,
                onPressed: _validInputs && _dirty ? _save : null,
              ),
            )
          else
            const StockRulesOwnerNote(),
        ],
      ),
    );
  }
}

/// Under a stock rule someone other than the owner can only read.
class StockRulesOwnerNote extends ConsumerWidget {
  const StockRulesOwnerNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(tProvider).lang;
    return Text(
      lang == 'ar'
          ? Act.stockRulesEdit.refusedAr
          : Act.stockRulesEdit.refusedEn,
      style: DashType.small.copyWith(color: context.madarColors.textSecondary),
    );
  }
}
