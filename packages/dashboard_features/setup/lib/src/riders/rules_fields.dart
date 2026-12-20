/// What a rider earns and whether they see their past orders, for one level
/// (web `features/riders/rules-fields.tsx`).
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'riders_data.dart';

enum RulesLevel { org, branch, rider }

/// The past-orders choice as a value the select can hold (null is "nothing
/// picked" to it).
enum _History { inherit, show, hide }

class RulesFields extends ConsumerWidget {
  const RulesFields({
    required this.level,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    super.key,
  });

  final RulesLevel level;
  final RulesDraft value;
  final ValueChanged<RulesDraft> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final org = level == RulesLevel.org;
    final inherit = t(
      level == RulesLevel.rider
          ? 'riders.sameAsBranch'
          : 'riders.sameAsBusiness',
    );
    final percent = value.pay == PayChoice.percent;
    final pay = DashSelectField<PayChoice>(
      key: const ValueKey('rid-pay'),
      label: t('riders.pay'),
      value: value.pay,
      enabled: enabled,
      options: [
        DashOption(
          value: PayChoice.inherit,
          label: org ? t('riders.payNone') : inherit,
        ),
        DashOption(value: PayChoice.fixed, label: t('riders.payFixed')),
        DashOption(value: PayChoice.percent, label: t('riders.payPercent')),
      ],
      onChanged: (v) => onChanged(value.withPay(v)),
    );
    final amount = value.pay == PayChoice.inherit
        ? null
        : DashNumberField(
            key: ValueKey('rid-amount-${value.pay.name}'),
            label: t(percent ? 'riders.amountPercent' : 'riders.amountEgp'),
            value: value.amount,
            decimals: 2,
            allowEmpty: true,
            enabled: enabled,
            errorText: value.amount == null || value.valid
                ? null
                : percent
                ? t('riders.badPercent')
                : t('riders.badAmount', args: {'max': RulesDraft.maxFixed}),
            onChanged: (v) => onChanged(value.withAmount(v)),
          );
    // The business has nobody above it: nothing said is "shown" there.
    final history = DashSelectField<_History>(
      key: const ValueKey('rid-history'),
      label: t('riders.history'),
      value: switch (value.showHistory) {
        null => org ? _History.show : _History.inherit,
        true => _History.show,
        false => _History.hide,
      },
      enabled: enabled,
      options: [
        if (!org) DashOption(value: _History.inherit, label: inherit),
        DashOption(value: _History.show, label: t('riders.historyShow')),
        DashOption(value: _History.hide, label: t('riders.historyHide')),
      ],
      onChanged: (v) => onChanged(
        value.withHistory(
          show: switch (v) {
            _History.inherit => null,
            _History.show => true,
            _History.hide => false,
          },
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 420;
        Widget row(Widget a, Widget? b) => wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.md,
                children: [
                  Expanded(child: a),
                  Expanded(child: b ?? const SizedBox.shrink()),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.md,
                children: [a, ?b],
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.lg,
          children: [row(pay, amount), row(history, null)],
        );
      },
    );
  }
}
