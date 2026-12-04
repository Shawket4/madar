/// "Split by item" — the order's lines under the "Who's serving?" strip, on a
/// branch that asks. The person tapped in the strip is the active one;
/// tapping a line gives it to them. A line of several units can be divided
/// into per-person counters, and a tip is given out by person.
///
/// Pure presentation over the core's [ServeSplitView]: who has which units,
/// what is still without a person, the tip row and whether it adds up are
/// all the core's answers. Nothing here adds anything up.
library;

import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:rust_bridge/rust_bridge.dart';

/// A line row's height floor: a thumb under queue pressure.
const double _lineMinHeight = 56;

class ServeSplitPanel extends StatelessWidget {
  const ServeSplitPanel({
    required this.view,
    required this.active,
    required this.activeName,
    required this.divided,
    required this.currency,
    required this.tr,
    required this.money,
    required this.onPaint,
    required this.onRest,
    required this.onToggleDivide,
    required this.onUnits,
    required this.onAddActive,
    required this.onRemovePerson,
    required this.onTip,
    super.key,
  });

  final ServeSplitView view;

  /// The active person (a user id) and their name; null until one is tapped.
  final String? active;
  final String? activeName;

  /// The lines whose Divide counters are open.
  final Set<String> divided;
  final String currency;
  final String Function(String) tr;

  /// A money figure as the core words it.
  final String Function(int minor) money;

  final ValueChanged<String> onPaint;
  final VoidCallback onRest;
  final ValueChanged<String> onToggleDivide;
  final void Function(String key, String userId, int units) onUnits;
  final ValueChanged<String> onAddActive;
  final void Function(String key, String userId) onRemovePerson;
  final void Function(String userId, int amountMinor) onTip;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final hasActive = active != null;
    final left = view.unassignedUnits;
    return Column(
      key: const ValueKey('serve-split-panel'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Text(
          hasActive
              ? tr('charge.split_tap_hint').replaceAll(
                  '{name}',
                  activeName ?? '',
                )
              : tr('charge.split_pick_first'),
          style: MadarType.bodySm.copyWith(color: colors.textSecondary),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(Radii.control),
            border: Border.all(color: colors.borderLight),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < view.lines.length; i++) ...[
                if (i > 0) const MadarHairline.row(),
                _SplitLine(
                  line: view.lines[i],
                  active: active,
                  activeName: activeName,
                  divided: divided.contains(view.lines[i].key),
                  tr: tr,
                  onPaint: onPaint,
                  onToggleDivide: onToggleDivide,
                  onUnits: onUnits,
                  onAddActive: onAddActive,
                  onRemovePerson: onRemovePerson,
                ),
              ],
            ],
          ),
        ),
        if (left > 0)
          Row(
            spacing: Space.md,
            children: [
              Expanded(
                child: Row(
                  spacing: Space.xs,
                  children: [
                    MadarGlyphIcon(
                      MadarGlyph.lock,
                      size: IconSize.sm,
                      color: colors.textSecondary,
                    ),
                    Flexible(
                      child: Text(
                        tr(
                          'charge.split_unassigned',
                        ).replaceAll('{count}', '$left'),
                        key: const ValueKey('serve-split-unassigned'),
                        style: MadarType.bodySm.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (hasActive)
                MadarButton(
                  key: const ValueKey('serve-split-rest'),
                  label: tr(
                    'charge.split_rest_to',
                  ).replaceAll('{name}', activeName ?? ''),
                  variant: MadarButtonVariant.secondary,
                  size: MadarButtonSize.compact,
                  onTap: onRest,
                ),
            ],
          ),
        if (view.tips.isNotEmpty)
          _TipRow(
            view: view,
            currency: currency,
            tr: tr,
            money: money,
            onTip: onTip,
          ),
      ],
    );
  }
}

/// One line: its name and quantity, who has it, and — for a line of several
/// units — Divide.
class _SplitLine extends StatelessWidget {
  const _SplitLine({
    required this.line,
    required this.active,
    required this.activeName,
    required this.divided,
    required this.tr,
    required this.onPaint,
    required this.onToggleDivide,
    required this.onUnits,
    required this.onAddActive,
    required this.onRemovePerson,
  });

  final ServeLineView line;
  final String? active;
  final String? activeName;
  final bool divided;
  final String Function(String) tr;
  final ValueChanged<String> onPaint;
  final ValueChanged<String> onToggleDivide;
  final void Function(String key, String userId, int units) onUnits;
  final ValueChanged<String> onAddActive;
  final void Function(String key, String userId) onRemovePerson;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final holders = line.servedBy.where((s) => s.units > 0).toList();
    final whole = line.unassigned == 0 && holders.isNotEmpty;
    final title = line.sizeLabel == null || line.sizeLabel!.isEmpty
        ? line.name
        : '${line.name} · ${line.sizeLabel}';
    // Who has it, as words: "Sara" for a whole line with one person, "Sara 2
    // · Ahmed 1" once it is shared, "No one yet" otherwise.
    final who = holders.isEmpty
        ? tr('charge.split_no_one')
        : holders.length == 1 && whole
        ? holders.first.name
        : holders.map((h) => '${h.name} ${h.units}').join(' · ');
    final canDivide = line.qty > 1;
    final activeOnLine =
        active != null && line.servedBy.any((s) => s.userId == active);

    final head = Semantics(
      key: ValueKey('serve-line-${line.key}'),
      button: true,
      enabled: active != null,
      label: '${line.qty} × $title, $who',
      excludeSemantics: true,
      child: TactileScale(
        haptic: false,
        onTap: active == null
            ? null
            : () {
                MadarHaptics.selection();
                onPaint(line.key);
              },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _lineMinHeight),
          child: Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              horizontal: Space.md,
              vertical: Space.sm,
            ),
            child: Row(
              spacing: Space.md,
              children: [
                Text(
                  '${line.qty}×',
                  style: MadarType.moneyMd.copyWith(color: colors.textPrimary),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MadarClippedText(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.button.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                      Row(
                        spacing: Space.xs,
                        children: [
                          if (whole)
                            MadarGlyphIcon(
                              MadarGlyph.checkCircle,
                              size: IconSize.sm,
                              color: colors.accent,
                              filled: true,
                            ),
                          Flexible(
                            child: MadarClippedText(
                              who,
                              key: ValueKey('serve-line-who-${line.key}'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MadarType.bodySm.copyWith(
                                color: whole
                                    ? colors.textPrimary
                                    : colors.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (canDivide)
                  MadarButton(
                    key: ValueKey('serve-divide-${line.key}'),
                    label: divided
                        ? tr('charge.split_divide_done')
                        : tr('charge.split_divide'),
                    variant: MadarButtonVariant.secondary,
                    size: MadarButtonSize.compact,
                    onTap: () => onToggleDivide(line.key),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!divided || !canDivide) return head;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        head,
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(
            Space.md,
            0,
            Space.md,
            Space.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Space.sm,
            children: [
              for (final s in line.servedBy)
                Row(
                  key: ValueKey('serve-units-${line.key}-${s.userId}'),
                  spacing: Space.md,
                  children: [
                    Expanded(
                      child: MadarClippedText(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MadarType.body.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    MadarStepper(
                      value: s.units,
                      // What the others leave: the core holds the same line.
                      max: s.units + line.unassigned,
                      dense: true,
                      decrementLabel: '− ${s.name}',
                      incrementLabel: '+ ${s.name}',
                      onChanged: (units) => onUnits(line.key, s.userId, units),
                    ),
                    MadarGlyphTile(
                      glyph: MadarGlyph.close,
                      semanticLabel: s.name,
                      dense: true,
                      onTap: () => onRemovePerson(line.key, s.userId),
                    ),
                  ],
                ),
              Row(
                spacing: Space.md,
                children: [
                  if (line.unassigned > 0)
                    Expanded(
                      child: Text(
                        tr(
                          'charge.split_left',
                        ).replaceAll('{count}', '${line.unassigned}'),
                        key: ValueKey('serve-left-${line.key}'),
                        style: MadarType.bodySm.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                  if (active != null && !activeOnLine)
                    MadarButton(
                      key: ValueKey('serve-add-${line.key}'),
                      label: tr(
                        'charge.split_add_person',
                      ).replaceAll('{name}', activeName ?? ''),
                      variant: MadarButtonVariant.secondary,
                      size: MadarButtonSize.compact,
                      glyph: MadarGlyph.plus,
                      onTap: () => onAddActive(line.key),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The tip by person: pre-filled by each person's items, each amount
/// editable. Says what is missing until the amounts add up to the tip.
class _TipRow extends StatelessWidget {
  const _TipRow({
    required this.view,
    required this.currency,
    required this.tr,
    required this.money,
    required this.onTip,
  });

  final ServeSplitView view;
  final String currency;
  final String Function(String) tr;
  final String Function(int minor) money;
  final void Function(String userId, int amountMinor) onTip;

  @override
  Widget build(BuildContext context) {
    final colors = context.madarColors;
    final left = view.tipsLeftMinor;
    final problem = left > 0
        ? tr('charge.split_tip_left').replaceAll('{amount}', money(left))
        : left < 0
        ? tr('charge.split_tip_over').replaceAll('{amount}', money(-left))
        : null;
    return Column(
      key: const ValueKey('serve-split-tips'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.sm,
      children: [
        Row(
          spacing: Space.md,
          children: [
            Expanded(
              child: Text(
                tr('charge.split_tip'),
                style: MadarType.title.copyWith(color: colors.textPrimary),
              ),
            ),
            MoneyText(
              view.tipMinor,
              currency: currency,
              style: MadarType.moneyMd,
              color: colors.textPrimary,
            ),
          ],
        ),
        for (final t in view.tips)
          Row(
            spacing: Space.md,
            children: [
              Expanded(
                child: MadarClippedText(
                  t.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MadarType.body.copyWith(color: colors.textPrimary),
                ),
              ),
              Expanded(
                child: MadarAmountField(
                  key: ValueKey('serve-tip-${t.userId}'),
                  amountMinor: t.amountMinor,
                  currencyCode: currency,
                  onAmountMinor: (minor) => onTip(t.userId, minor),
                ),
              ),
            ],
          ),
        if (problem != null)
          Row(
            spacing: Space.xs,
            children: [
              MadarGlyphIcon(
                MadarGlyph.lock,
                size: IconSize.sm,
                color: colors.warning,
              ),
              Flexible(
                child: Text(
                  problem,
                  key: const ValueKey('serve-split-tip-problem'),
                  style: MadarType.bodySm.copyWith(color: colors.textSecondary),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
