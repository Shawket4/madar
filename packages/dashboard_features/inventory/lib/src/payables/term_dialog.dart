/// The payment term dialog: a name and one or more instalments, each a
/// percent or a fixed amount, due a number of days after the bill date, at
/// the end of the month plus days, or on a day of next month. The LAST line
/// always takes whatever is left, so the parts add up exactly to the bill.
library;

import 'package:dashboard_api/dashboard_api.dart'
    show
        DueMode,
        PaymentTerm,
        PaymentTermInput,
        PaymentTermLineInput,
        TermLineKind;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'payables_data.dart';
import 'payables_logic.dart';

Future<bool?> showTermDialog(
  BuildContext context, {
  required String orgId,
  PaymentTerm? term,
}) => showDashDialog<bool>(
  context,
  width: 600,
  builder: (_) => TermDialog(orgId: orgId, term: term),
);

/// One line as it is typed.
class TermLineDraft {
  TermLineDraft({
    this.kind = TermLineKind.percent,
    this.percent = '100',
    this.amount,
    this.mode = DueMode.daysAfter,
    this.days = '0',
    this.dayOfMonth = '1',
  });

  TermLineKind kind;
  String percent;
  int? amount;
  DueMode mode;
  String days;
  String dayOfMonth;

  int? get daysValue {
    final n = int.tryParse(days.trim());
    return n != null && n >= 0 ? n : null;
  }

  int? get dayValue {
    final n = int.tryParse(dayOfMonth.trim());
    return n != null && n >= 1 && n <= 31 ? n : null;
  }

  bool valid({required bool last}) {
    final due = mode == DueMode.dayOfNextMonth
        ? dayValue != null
        : daysValue != null;
    if (last) return due;
    final share = kind == TermLineKind.percent
        ? (percentTextToBp(percent) ?? 0) > 0
        : (amount ?? 0) > 0;
    return due && share;
  }

  PaymentTermLineInput toInput({required bool last}) {
    // The last line takes the rest whatever its value; send it as 100%.
    final asRest = last;
    final percent = asRest || kind == TermLineKind.percent;
    return PaymentTermLineInput(
      kind: percent ? TermLineKind.percent : TermLineKind.fixed,
      percentBp: percent
          ? (asRest ? 10000 : percentTextToBp(this.percent))
          : null,
      amount: percent ? null : amount,
      dueMode: mode,
      days: mode == DueMode.dayOfNextMonth ? 0 : daysValue,
      dayOfMonth: mode == DueMode.dayOfNextMonth ? dayValue : null,
    );
  }
}

class TermDialog extends ConsumerStatefulWidget {
  const TermDialog({required this.orgId, this.term, super.key});

  final String orgId;
  final PaymentTerm? term;

  @override
  ConsumerState<TermDialog> createState() => _TermDialogState();
}

class _TermDialogState extends ConsumerState<TermDialog> {
  String _name = '';
  String _note = '';
  bool _active = true;
  final List<TermLineDraft> _lines = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final x = widget.term;
    if (x == null) {
      _lines.add(TermLineDraft());
      return;
    }
    _name = x.name;
    _note = x.note ?? '';
    _active = x.isActive;
    for (final l in x.lines) {
      _lines.add(
        TermLineDraft(
          kind: l.kind,
          percent: bpToPercentText(l.percentBp ?? 0),
          amount: l.amount,
          mode: l.dueMode,
          days: '${l.days}',
          dayOfMonth: '${l.dayOfMonth ?? 1}',
        ),
      );
    }
  }

  bool get _valid =>
      _name.trim().isNotEmpty &&
      _lines.isNotEmpty &&
      [
        for (final (i, l) in _lines.indexed)
          l.valid(last: i == _lines.length - 1),
      ].every((v) => v);

  Future<void> _save() async {
    if (!_valid) return;
    final t = ref.read(tProvider);
    final api = ref.read(apiProvider).payables;
    final bus = ref.read(realtimeBusProvider);
    final body = PaymentTermInput(
      name: _name.trim(),
      note: _note.trim().isEmpty ? null : _note.trim(),
      isActive: _active,
      lines: [
        for (final (i, l) in _lines.indexed)
          l.toInput(last: i == _lines.length - 1),
      ],
    );
    setState(() => _busy = true);
    try {
      if (widget.term == null) {
        await api.createPaymentTerm(orgId: widget.orgId, body: body);
      } else {
        await api.updatePaymentTerm(id: widget.term!.id, body: body);
      }
      bus.invalidate(payablesPathFamilies);
      if (!mounted) return;
      DashToast.success(context, t('payables.toast.saved'));
      Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      DashToast.error(context, errorMessage(e, t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    return DashSurface(
      title: widget.term == null
          ? t('payables.action.newTerm')
          : widget.term!.name,
      description: t('payables.terms.lastTakesRest'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          DashTextField(
            key: const ValueKey('term-name'),
            label: t('payables.terms.name'),
            value: _name,
            autofocus: true,
            onChanged: (v) => setState(() => _name = v),
          ),
          DashTextField(
            key: const ValueKey('term-note'),
            label: t('payables.field.note'),
            value: _note,
            onChanged: (v) => setState(() => _note = v),
          ),
          for (final (i, l) in _lines.indexed)
            Container(
              key: ValueKey('term-line-$i'),
              padding: const EdgeInsets.all(Space.md),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(Radii.sm),
                border: Border.all(color: c.hairline),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Space.sm,
                    children: [
                      if (i < _lines.length - 1) ...[
                        Expanded(
                          child: DashSelectField<TermLineKind>(
                            key: ValueKey('term-line-$i-kind'),
                            label: t('payables.field.lineTotal'),
                            options: [
                              DashOption(
                                value: TermLineKind.percent,
                                label: t('payables.terms.kind.percent'),
                              ),
                              DashOption(
                                value: TermLineKind.fixed,
                                label: t('payables.terms.kind.fixed'),
                              ),
                            ],
                            value: l.kind,
                            onChanged: (v) => setState(() => l.kind = v),
                          ),
                        ),
                        Expanded(
                          child: l.kind == TermLineKind.percent
                              ? DashTextField(
                                  key: ValueKey('term-line-$i-percent'),
                                  label:
                                      '${t('payables.terms.kind.percent')} %',
                                  value: l.percent,
                                  mono: true,
                                  textDirection: TextDirection.ltr,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                        decimal: true,
                                      ),
                                  onChanged: (v) =>
                                      setState(() => l.percent = v),
                                )
                              : DashMoneyField(
                                  key: ValueKey('term-line-$i-amount'),
                                  label: t('payables.field.amount'),
                                  value: l.amount,
                                  allowEmpty: true,
                                  onChanged: (v) =>
                                      setState(() => l.amount = v),
                                ),
                        ),
                      ] else
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(top: Space.sm),
                            child: Text(
                              t('payables.terms.rest'),
                              style: DashType.bodyMedium.copyWith(
                                color: c.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      if (_lines.length > 1)
                        DashIconButton(
                          key: ValueKey('term-line-$i-remove'),
                          icon: 'trash-2',
                          semanticLabel: t('payables.action.removeLine'),
                          onPressed: () => setState(() => _lines.removeAt(i)),
                        ),
                    ],
                  ),
                  LayoutBuilder(
                    builder: (context, box) {
                      final mode = DashSelectField<DueMode>(
                          key: ValueKey('term-line-$i-mode'),
                          label: t('payables.terms.dueMode'),
                          options: [
                            for (final m in DueMode.values)
                              if (m.isKnown)
                                DashOption(
                                  value: m,
                                  label: t('payables.terms.mode.${m.value}'),
                                ),
                          ],
                          value: l.mode,
                          onChanged: (v) => setState(() => l.mode = v),
                        );
                      final day = l.mode == DueMode.dayOfNextMonth
                            ? DashTextField(
                                key: ValueKey('term-line-$i-day'),
                                label: t('payables.terms.dayOfMonth'),
                                value: l.dayOfMonth,
                                mono: true,
                                textDirection: TextDirection.ltr,
                                keyboardType: TextInputType.number,
                                onChanged: (v) =>
                                    setState(() => l.dayOfMonth = v),
                              )
                            : DashTextField(
                                key: ValueKey('term-line-$i-days'),
                                label: t('payables.terms.days'),
                                value: l.days,
                                mono: true,
                                textDirection: TextDirection.ltr,
                                keyboardType: TextInputType.number,
                                onChanged: (v) => setState(() => l.days = v),
                              );
                      // Side by side only where both have room; the mode
                      // picker never runs under the days field.
                      if (box.maxWidth < 440) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: Space.sm,
                          children: [mode, day],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: Space.sm,
                        children: [
                          Expanded(flex: 2, child: mode),
                          SizedBox(width: 140, child: day),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: DashButton(
              key: const ValueKey('term-add-line'),
              label: t('payables.action.addLine'),
              icon: 'plus-circle',
              variant: DashButtonVariant.outline,
              size: DashButtonSize.compact,
              onPressed: () => setState(() => _lines.add(TermLineDraft())),
            ),
          ),
          if (widget.term != null)
            DashSwitchField(
              key: const ValueKey('term-active'),
              label: t('payables.terms.active'),
              value: _active,
              onChanged: (v) => setState(() => _active = v),
            ),
        ],
      ),
      actions: [
        DashButton(
          label: t('common.cancel'),
          variant: DashButtonVariant.outline,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        DashButton(
          key: const ValueKey('term-save'),
          label: t('common.save'),
          loading: _busy,
          onPressed: _valid ? _save : null,
        ),
      ],
    );
  }
}
