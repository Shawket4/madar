/// Create or edit a payment term: instalments (percent or fixed), when each
/// falls due; the last takes the rest (web `term-dialog.tsx`).
library;

import 'package:dashboard_api/dashboard_api.dart'
    show DueMode, PaymentTerm, PaymentTermInput, TermLineKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'stock_rules.dart';
import 'stock_rules_data.dart';

Future<void> showTermDialog(
  BuildContext context, {
  required String orgId,
  PaymentTerm? term,
}) => DashDialog.show<void>(
  context,
  size: DashDialogSize.lg,
  builder: (_) => TermDialog(orgId: orgId, term: term),
);

class TermDialog extends ConsumerStatefulWidget {
  const TermDialog({required this.orgId, this.term, super.key});

  final String orgId;
  final PaymentTerm? term;

  @override
  ConsumerState<TermDialog> createState() => _TermDialogState();
}

class _TermDialogState extends ConsumerState<TermDialog> {
  late String _name = widget.term?.name ?? '';
  late bool _active = widget.term?.isActive ?? true;
  late List<TermLineDraft> _lines = [
    for (final l in widget.term?.lines ?? const []) TermLineDraft.of(l),
    if (widget.term == null) const TermLineDraft(),
  ];
  bool _busy = false;

  bool get _valid =>
      _name.trim().isNotEmpty &&
      _lines.isNotEmpty &&
      _lines.every((l) => l.hasDue) &&
      _lines.take(_lines.length - 1).every((l) => l.hasShare);

  void _set(int i, TermLineDraft line) => setState(
    () => _lines = [for (final (j, l) in _lines.indexed) j == i ? line : l],
  );

  Future<void> _save() async {
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final term = widget.term;
    final body = PaymentTermInput(
      name: _name.trim(),
      // Kept: the PUT writes the whole term.
      note: term?.note,
      isActive: _active,
      lines: termLines(_lines),
    );
    setState(() => _busy = true);
    try {
      if (term == null) {
        await api.createPaymentTerm(orgId: widget.orgId, body: body);
      } else {
        await api.updatePaymentTerm(id: term.id, body: body);
      }
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
      return;
    }
    bus.invalidate(stockRulePaths);
    if (!mounted) return;
    DashToast.success(context, t('payables.toast.saved'));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    return DashDialog(
      title: widget.term?.name ?? t('payables.action.newTerm'),
      description: t('payables.terms.lastTakesRest'),
      actions: DashDialogActions(onSave: _valid ? _save : null, busy: _busy),
      children: [
        DashTextField(
          key: const ValueKey('term-name'),
          label: t('payables.terms.name'),
          value: _name,
          autofocus: widget.term == null,
          onChanged: (v) => setState(() => _name = v),
        ),
        for (final (i, l) in _lines.indexed) _line(t, i, l),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DashButton(
            key: const ValueKey('term-add-line'),
            label: t('payables.action.addLine'),
            icon: 'plus',
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: () =>
                setState(() => _lines = [..._lines, const TermLineDraft()]),
          ),
        ),
        DashSwitchField(
          key: const ValueKey('term-active'),
          label: t('payables.terms.active'),
          value: _active,
          onChanged: (v) => setState(() => _active = v),
        ),
      ],
    );
  }

  Widget _line(Translator t, int i, TermLineDraft l) {
    final c = context.madarColors;
    final last = i == _lines.length - 1;
    final share = last
        ? Text(
            t('payables.terms.rest'),
            style: DashType.bodyMedium.copyWith(color: c.textPrimary),
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            spacing: Space.sm,
            children: [
              Expanded(
                child: DashSelect<TermLineKind>(
                  key: ValueKey('term-line-$i-kind'),
                  semanticLabel: t('payables.field.amount'),
                  value: l.kind,
                  onChanged: (v) => _set(i, l.copyWith(kind: v)),
                  options: [
                    for (final k in TermLineKind.values)
                      DashOption(
                        value: k,
                        label: t('payables.terms.kind.${k.value}'),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: l.kind == TermLineKind.percent
                    ? DashNumberInput(
                        key: ValueKey('term-line-$i-percent'),
                        semanticLabel: t('payables.terms.kind.percent'),
                        value: l.percentBp == null
                            ? null
                            : bpToPct(l.percentBp!),
                        onChanged: (v) => _set(
                          i,
                          l.copyWith(
                            percentBp: () => v == null ? null : pctToBp(v),
                          ),
                        ),
                        max: 100,
                        decimals: 2,
                        suffix: '%',
                        allowEmpty: true,
                      )
                    : DashMoneyField(
                        key: ValueKey('term-line-$i-amount'),
                        value: l.amount,
                        onChanged: (v) => _set(i, l.copyWith(amount: () => v)),
                        allowEmpty: true,
                      ),
              ),
            ],
          );
    final mode = DashSelectField<DueMode>(
      key: ValueKey('term-line-$i-mode'),
      label: t('payables.terms.dueMode'),
      value: l.mode,
      onChanged: (v) => _set(i, l.copyWith(mode: v)),
      options: [
        for (final m in DueMode.values)
          DashOption(value: m, label: t('payables.terms.mode.${m.value}')),
      ],
    );
    final monthly = l.mode == DueMode.dayOfNextMonth;
    final days = DashNumberField(
      key: ValueKey('term-line-$i-days'),
      label: t(monthly ? 'payables.terms.dayOfMonth' : 'payables.terms.days'),
      value: (monthly ? l.dayOfMonth : l.days).toDouble(),
      onChanged: (v) => _set(
        i,
        monthly
            ? l.copyWith(dayOfMonth: dashWhole(v))
            : l.copyWith(days: dashWhole(v)),
      ),
      min: monthly ? 1 : 0,
      max: monthly ? 28 : 365,
      decimals: 0,
    );
    return Container(
      key: ValueKey('term-line-$i'),
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              Expanded(child: share),
              if (_lines.length > 1)
                DashIconButton(
                  key: ValueKey('term-line-$i-remove'),
                  icon: 'x',
                  semanticLabel: t('payables.action.removeLine'),
                  onPressed: () => setState(
                    () => _lines = [
                      for (final (j, x) in _lines.indexed)
                        if (j != i) x,
                    ],
                  ),
                ),
            ],
          ),
          if (DashBreakpoints.isPhone(context)) ...[
            mode,
            days,
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: Space.sm,
              children: [
                Expanded(flex: 2, child: mode),
                Expanded(child: days),
              ],
            ),
        ],
      ),
    );
  }
}
