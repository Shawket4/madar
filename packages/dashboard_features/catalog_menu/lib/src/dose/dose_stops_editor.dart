/// Named stops on a dose dial (the web's stops editor): rows of a name, an
/// Arabic name and an amount, add and remove; and the read-only line of
/// stops a level shows when it is not being edited. One editor for every
/// level (the organisation's in the group editor, a branch's on the pricing
/// page, a drink's in the studio): it holds nothing itself, the caller owns
/// the list and gets every change back.
library;

import 'package:dashboard_api/dashboard_api.dart' show DoseStop, GroupAmount;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'dose_model.dart';

/// The stops editor's words for [dial] (its range and step in the app's
/// numbers); with no dial yet, the range and step words are never shown.
StopMessages stopMessages(Translator t, AmountText fmt, Dial? dial) {
  String n(int ticks) =>
      dial == null ? '' : fmt(dial.amountOf(ticks), dial.decimals);
  return StopMessages(
    required: t('menu.dose.errors.required'),
    name: t('menu.dose.stops.errors.name'),
    tooLong: t('menu.dose.stops.errors.tooLong'),
    range: t(
      'menu.dose.stops.errors.range',
      args: {'min': n(dial?.min ?? 0), 'max': n(dial?.max ?? 0)},
    ),
    step: t('menu.dose.stops.errors.step', args: {'step': n(dial?.step ?? 0)}),
    duplicate: t('menu.dose.stops.errors.duplicate'),
    tooMany: t('menu.dose.stops.errors.tooMany'),
  );
}

/// The rows. [errors] by [StopField] path; [keyPrefix] names the fields for
/// tests and keeps two editors on one page apart.
class DoseStopsEditor extends ConsumerWidget {
  const DoseStopsEditor({
    required this.stops,
    required this.errors,
    required this.enabled,
    required this.onChanged,
    required this.keyPrefix,
    this.unit,
    this.onSubmit,
    super.key,
  });

  final List<StopDraft> stops;
  final Map<String, String> errors;
  final bool enabled;
  final ValueChanged<List<StopDraft>> onChanged;
  final String keyPrefix;

  /// The dial's unit word, shown after each amount ("tsp").
  final String? unit;
  final VoidCallback? onSubmit;

  static const double _amountWidth = Space.xxl * 3;

  /// Wide enough for the three fields side by side.
  static const double _rowMin = Space.xxl * 14;

  void _set(int i, StopDraft next) =>
      onChanged([for (final (j, s) in stops.indexed) j == i ? next : s]);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final nameLabel = t('menu.dose.stops.name');
    final arLabel = context.dashStrings.arabicLabel(nameLabel);
    final amountLabel = (unit ?? '').trim().isEmpty
        ? t('menu.dose.stops.amount')
        : '${t('menu.dose.stops.amount')} (${unit!.trim()})';
    final listError = errors[StopField.list];

    Widget row(int i, StopDraft s, bool wide) {
      final name = DashTextField(
        key: ValueKey('$keyPrefix-label-$i'),
        label: nameLabel,
        value: s.label,
        enabled: enabled,
        errorText: errors[StopField.label(i)],
        onChanged: (v) => _set(i, s.copyWith(label: v)),
        onSubmitted: onSubmit == null ? null : (_) => onSubmit!(),
      );
      final ar = DashTextField(
        key: ValueKey('$keyPrefix-ar-$i'),
        label: arLabel,
        value: s.labelAr,
        enabled: enabled,
        textDirection: TextDirection.rtl,
        errorText: errors[StopField.labelAr(i)],
        onChanged: (v) => _set(i, s.copyWith(labelAr: v)),
        onSubmitted: onSubmit == null ? null : (_) => onSubmit!(),
      );
      final amount = SizedBox(
        width: _amountWidth,
        child: DashTextField(
          key: ValueKey('$keyPrefix-amount-$i'),
          label: amountLabel,
          value: s.amount,
          enabled: enabled,
          mono: true,
          errorText: errors[StopField.amount(i)],
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          // A finer amount than the dial is refused in words, never rounded.
          inputFormatters: [
            dashLatinDigits,
            FilteringTextInputFormatter.allow(RegExp('[0-9.]')),
          ],
          onChanged: (v) => _set(i, s.copyWith(amount: v)),
          onSubmitted: onSubmit == null ? null : (_) => onSubmit!(),
        ),
      );
      final remove = Padding(
        padding: const EdgeInsets.only(top: Space.lg + Space.xs),
        child: DashIconButton(
          key: ValueKey('$keyPrefix-remove-$i'),
          icon: 'x',
          semanticLabel: t('menu.dose.stops.remove'),
          onPressed: enabled
              ? () => onChanged([
                  for (final (j, x) in stops.indexed)
                    if (j != i) x,
                ])
              : null,
        ),
      );
      return KeyedSubtree(
        key: s.key,
        child: wide
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.sm,
                children: [
                  Expanded(child: name),
                  Expanded(child: ar),
                  amount,
                  remove,
                ],
              )
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Space.sm,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Space.sm,
                      children: [name, ar, amount],
                    ),
                  ),
                  remove,
                ],
              ),
      );
    }

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= _rowMin;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Space.sm,
          children: [
            for (final (i, s) in stops.indexed) row(i, s, wide),
            if (listError != null)
              Text(listError, style: DashType.small.copyWith(color: c.danger)),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashButton(
                key: ValueKey('$keyPrefix-add'),
                label: t('menu.dose.stops.add'),
                icon: 'plus',
                variant: DashButtonVariant.outline,
                size: DashButtonSize.compact,
                onPressed: enabled && stops.length < mostStops
                    ? () => onChanged([...stops, StopDraft()])
                    : null,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A level's stops read, not edited: "Sada · 0 tsp", "Mazboot · 1 tsp"…, or
/// "No named stops".
class DoseStopChips extends ConsumerWidget {
  const DoseStopChips({required this.stops, required this.rule, super.key});

  final List<DoseStop> stops;
  final GroupAmount rule;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    if (stops.isEmpty) {
      return Text(
        t('menu.dose.stops.none'),
        style: DashType.small.copyWith(color: c.textSecondary),
      );
    }
    final fmt = amountText(ref.watch(formatProvider));
    final sorted = [...stops]..sort((a, b) => a.amount.compareTo(b.amount));
    return Wrap(
      spacing: Space.xs + DashMetrics.hair,
      runSpacing: Space.xs + DashMetrics.hair,
      children: [
        for (final s in sorted)
          DashBadge(stopText(s, rule, fmt, t.lang), outline: true),
      ],
    );
  }
}
