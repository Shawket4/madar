/// Order approval and what a supplier bill is checked against (web
/// `purchasing-tab.tsx`). The tolerance is typed in percent and travels as
/// basis points.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show BillControl, PurchasingSettings;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shared/rule_choice.dart';
import '../shared/rules_read.dart';
import '../shared/setup_note.dart';
import 'counts_form.dart' show shortField;
import 'stock_rules.dart';
import 'stock_rules_data.dart';

/// An amount's box (the web's `max-w-72`).
const double _amountField = 288;

class PurchasingForm extends ConsumerStatefulWidget {
  const PurchasingForm({required this.orgId, super.key});

  final String orgId;

  @override
  ConsumerState<PurchasingForm> createState() => _PurchasingFormState();
}

class _PurchasingFormState extends ConsumerState<PurchasingForm> {
  /// The rules as edited; null = as saved.
  PurchasingRules? _draft;
  bool _busy = false;

  /// The limit box holds text that is no amount: Save is refused, never sent
  /// as "no limit". [_resets] puts the box back on Discard.
  bool _unread = false;
  int _resets = 0;

  Future<void> _save(PurchasingRules next) async {
    if (_unread || !next.toleranceBp.isFinite) {
      DashToast.error(context, ref.read(tProvider)('inputs.unreadable'));
      return;
    }
    final sent = _draft;
    await saveRules(
      ref,
      busy: (v) => setState(() => _busy = v),
      send: (api) => api.payables.putPurchasingSettings(
        orgId: widget.orgId,
        body: next.toBody(),
      ),
      paths: stockRulePaths,
      read: purchasingRulesProvider(widget.orgId).future,
      // A change made while it was out stays to be saved.
      saved: () => setState(() {
        if (_draft == sent) _draft = null;
      }),
    );
  }

  @override
  Widget build(BuildContext context) => RulesRead<PurchasingSettings>(
    provider: purchasingRulesProvider(widget.orgId),
    builder: _form,
  );

  Widget _form(BuildContext context, PurchasingSettings data) {
    final t = ref.watch(tProvider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.orgSettingsEdit)),
    );
    final saved = PurchasingRules.of(data);
    final form = _draft ?? saved;
    void set(PurchasingRules next) =>
        setState(() => _draft = next == saved ? null : next);

    Widget box(double width, Widget field) => Align(
      alignment: AlignmentDirectional.centerStart,
      child: SizedBox(width: width, child: field),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.xl,
      children: [
        if (!canEdit)
          SetupNote(
            key: const ValueKey('stock-rules-ro'),
            t('payables.settings.readOnly'),
          ),
        DashFormSection(
          title: t('stockSettings.orders'),
          children: [
            box(
              _amountField,
              KeyedSubtree(
                key: ValueKey(_resets),
                child: DashMoneyField(
                  key: const ValueKey('po-limit'),
                  label: t('payables.settings.poApproveOver'),
                  value: form.approveOver,
                  onChanged: (v) => set(form.copyWith(approveOver: () => v)),
                  onUnreadable: (v) => setState(() => _unread = v),
                  allowEmpty: true,
                  emptyLabel: t('stockSettings.noLimit'),
                  enabled: canEdit,
                ),
              ),
            ),
          ],
        ),
        DashFormSection(
          title: t('stockSettings.bills'),
          children: [
            RuleChoice<BillControl>(
              key: const ValueKey('bill-control'),
              label: t('payables.settings.billControl'),
              value: form.billControl,
              enabled: canEdit,
              onChanged: (v) => set(form.copyWith(billControl: v)),
              options: [
                DashOption(
                  value: BillControl.received,
                  label: t('stockSettings.billReceived'),
                  hint: t('stockSettings.billReceivedHint'),
                ),
                DashOption(
                  value: BillControl.ordered,
                  label: t('stockSettings.billOrdered'),
                  hint: t('stockSettings.billOrderedHint'),
                ),
              ],
            ),
            box(
              shortField,
              DashNumberField(
                key: const ValueKey('bill-tolerance'),
                label: t('payables.settings.tolerance'),
                value: bpToPct(form.toleranceBp),
                onChanged: (v) =>
                    set(form.copyWith(toleranceBp: pctToBp(v ?? 0))),
                max: 100,
                decimals: 2,
                suffix: '%',
                enabled: canEdit,
              ),
            ),
            DashSwitchField(
              key: const ValueKey('bill-blocks'),
              label: t('payables.settings.matchBlocks'),
              value: form.matchBlocks,
              onChanged: (v) => set(form.copyWith(matchBlocks: v)),
              enabled: canEdit,
            ),
          ],
        ),
        DashSaveBar(
          dirty: _draft != null,
          busy: _busy,
          onSave: () => _save(form),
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
