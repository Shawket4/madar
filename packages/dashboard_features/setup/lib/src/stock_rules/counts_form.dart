/// Count tolerance and transfer rules: one form, saved by the owner; anyone
/// else who runs stock reads it (web `counts-tab.tsx`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show LocationMarkup, OrgInventorySettings, TransferPricing, TransferRule;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/field_grid.dart';
import '../shared/rule_choice.dart';
import '../shared/rules_read.dart';
import '../shared/setup_note.dart';
import 'stock_rules.dart';
import 'stock_rules_data.dart';

/// A short number's box (the web's `max-w-48`).
const double shortField = 192;

/// The largest markup (percent), and the hours before a transfer is overdue.
const double _maxMarkup = 500;
const double _maxOverdue = 720;

class CountsForm extends ConsumerStatefulWidget {
  const CountsForm({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<CountsForm> createState() => _CountsFormState();
}

class _CountsFormState extends ConsumerState<CountsForm> {
  /// The rules as edited; null = as saved.
  CountRules? _draft;
  bool _busy = false;

  /// The transfer limit box holds text that is no amount: Save is refused,
  /// never sent as "no limit". [_resets] puts the box back on Discard.
  bool _unread = false;
  int _resets = 0;

  Future<void> _save(
    CountRules saved,
    CountRules next,
    List<String> places,
  ) async {
    if (_unread || !next.readable) {
      DashToast.error(context, ref.read(tProvider)('inputs.unreadable'));
      return;
    }
    final sent = _draft;
    await saveRules(
      ref,
      busy: (v) => setState(() => _busy = v),
      send: (api) => api.inventory.updateInventorySettings(
        orgId: widget.orgId,
        body: countPatch(saved, next, places)!,
      ),
      paths: stockRulePaths,
      read: countRulesProvider(widget.orgId).future,
      // A change made while it was out stays to be saved.
      saved: () => setState(() {
        if (_draft == sent) _draft = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) => RulesRead<OrgInventorySettings>(
    provider: countRulesProvider(widget.orgId),
    builder: _form,
  );

  Widget _form(BuildContext context, OrgInventorySettings data) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select(
        (a) => a.may(Act.stockRulesEdit, olderServer: a.owner),
      ),
    );
    final saved = CountRules.of(data);
    final form = _draft ?? saved;
    final places = data.transferLocationMarkups ?? const <LocationMarkup>[];
    final ids = [for (final p in places) p.branchId];
    void set(CountRules next) => setState(
      () => _draft = next.readable && countPatch(saved, next, ids) == null
          ? null
          : next,
    );
    const transfers = 'inventory.settings.transfers';

    Widget percent(
      String key,
      String? label,
      double value,
      double max,
      ValueChanged<double?> onChanged,
    ) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: SizedBox(
        width: shortField,
        child: DashNumberField(
          key: ValueKey(key),
          label: label,
          value: value,
          onChanged: onChanged,
          max: max,
          decimals: 2,
          suffix: '%',
          enabled: canEdit,
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        if (!canEdit)
          SetupNote(
            key: const ValueKey('stock-rules-ro'),
            t('printing.readOnly'),
          ),
        DashFormSection(
          title: t('stockSettings.counts'),
          hint: t('inventory.settings.varianceThresholdHint'),
          children: [
            percent(
              'count-tolerance',
              t('stockSettings.tolerance'),
              form.tolerancePct,
              100,
              (v) => set(form.copyWith(tolerancePct: v)),
            ),
          ],
        ),
        DashFormSection(
          title: t('$transfers.title'),
          hint: t('stockSettings.transfersHint'),
          children: [
            RuleChoice<TransferRule>(
              key: const ValueKey('transfer-rule'),
              label: t('$transfers.rule'),
              value: form.rule,
              enabled: canEdit,
              onChanged: (v) => set(form.copyWith(rule: v)),
              options: [
                DashOption(
                  value: TransferRule.open,
                  label: t('$transfers.ruleOpen'),
                  hint: t('$transfers.ruleOpenHint'),
                ),
                DashOption(
                  value: TransferRule.requestAccept,
                  label: t('$transfers.ruleRequestAccept'),
                  hint: t('$transfers.ruleRequestAcceptHint'),
                ),
              ],
            ),
            FieldGrid(
              children: [
                KeyedSubtree(
                  key: ValueKey(_resets),
                  child: DashMoneyField(
                    key: const ValueKey('transfer-limit'),
                    label: t('stockSettings.transferLimit'),
                    description: t('stockSettings.approvers'),
                    value: form.approveOver,
                    onChanged: (v) => set(form.copyWith(approveOver: () => v)),
                    onUnreadable: (v) => setState(() => _unread = v),
                    allowEmpty: true,
                    emptyLabel: t('stockSettings.noLimit'),
                    min: 1,
                    enabled: canEdit,
                  ),
                ),
                DashNumberField(
                  key: const ValueKey('transfer-overdue'),
                  label: t('$transfers.overdueHours'),
                  value: form.overdueHours.toDouble(),
                  onChanged: (v) =>
                      set(form.copyWith(overdueHours: dashWhole(v))),
                  min: 1,
                  max: _maxOverdue,
                  decimals: 0,
                  suffix: t('$transfers.hours'),
                  enabled: canEdit,
                ),
              ],
            ),
            DashSwitchField(
              key: const ValueKey('transfer-partial'),
              label: t('$transfers.partialReceive'),
              description: t('$transfers.partialReceiveHint'),
              value: form.partialReceive,
              onChanged: (v) => set(form.copyWith(partialReceive: v)),
              enabled: canEdit,
            ),
            DashSwitchField(
              key: const ValueKey('transfer-review'),
              label: t('$transfers.differenceReview'),
              description: t('$transfers.differenceReviewHint'),
              value: form.differenceReview,
              onChanged: (v) => set(form.copyWith(differenceReview: v)),
              enabled: canEdit,
            ),
          ],
        ),
        DashFormSection(
          title: t('stockSettings.pricing'),
          hint: t('$transfers.pricingHint'),
          children: [
            RuleChoice<TransferPricing>(
              key: const ValueKey('transfer-pricing'),
              label: t('stockSettings.pricing'),
              value: form.pricing,
              enabled: canEdit,
              // The markup boxes go with the choice: one that could not be read
              // is as saved again.
              onChanged: (v) => set(
                form.markupsReadable
                    ? form.copyWith(pricing: v)
                    : form.copyWith(
                        pricing: v,
                        markupBp: saved.markupBp,
                        markups: saved.markups,
                      ),
              ),
              options: [
                DashOption(
                  value: TransferPricing.cost,
                  label: t('$transfers.pricingCost'),
                ),
                DashOption(
                  value: TransferPricing.costPlus,
                  label: t('$transfers.pricingCostPlus'),
                ),
              ],
            ),
            if (form.pricing == TransferPricing.costPlus) ...[
              percent(
                'transfer-markup',
                t('$transfers.markup'),
                bpToPct(form.markupBp),
                _maxMarkup,
                (v) => set(form.copyWith(markupBp: pctToBp(v ?? 0))),
              ),
              if (places.length > 1 || form.markups.isNotEmpty)
                DashBranchExceptions<num>(
                  key: const ValueKey('differ-markup'),
                  branches: [
                    for (final p in places)
                      DashBranch(id: p.branchId, name: p.branchName),
                  ],
                  value: form.markups,
                  enabled: canEdit,
                  initial: (_) => form.markupBp,
                  onChange: (v) => set(form.copyWith(markups: v)),
                  render: (bp, onChange, place) => percent(
                    'markup-${place.id}',
                    null,
                    bpToPct(bp),
                    _maxMarkup,
                    (v) => onChange(pctToBp(v ?? 0)),
                  ),
                ),
            ],
          ],
        ),
        DashSaveBar(
          dirty: _draft != null,
          busy: _busy,
          onSave: () => _save(saved, form, ids),
          onDiscard: () => setState(() {
            _draft = null;
            _unread = false;
            _resets++;
          }),
        ),
      ],
    );
  }
}
