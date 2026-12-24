/// One owner's allow-list (web `allow-list-editor.tsx`): off = no restriction
/// (inherits the wider scope); on = only the ticked methods. The page holds
/// the value and has the one Save.
library;

import 'package:dashboard_api/dashboard_api.dart' show AllowList;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'pm_data.dart';

/// A method an editor offers: its id and its name in the active language.
typedef PmChoice = ({String id, String name});

class AllowListEditor extends ConsumerWidget {
  const AllowListEditor({
    required this.title,
    required this.value,
    required this.methods,
    required this.onChange,
    this.mono = false,
    this.showEmpty = false,
    super.key,
  });

  final String title;
  final AllowList value;
  final List<PmChoice> methods;
  final ValueChanged<AllowList> onChange;

  /// The title is a device code.
  final bool mono;

  /// Save was refused: say it when the list is empty.
  final bool showEmpty;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final restricted = value.restricted;
    final ids = value.paymentMethodIds;
    void restrict(bool on) =>
        onChange(AllowList(restricted: on, paymentMethodIds: ids));
    final c = context.madarColors;
    final twoColumns = MediaQuery.sizeOf(context).width >= DashBreakpoints.sm;
    final pad = twoColumns ? Space.card : Space.lg;
    final choices = [
      for (final m in methods)
        _Choice(
          key: ValueKey('allow-choice-${m.id}'),
          name: m.name,
          checked: ids.contains(m.id),
          onChanged: (on) => onChange(
            AllowList(
              restricted: true,
              paymentMethodIds: on
                  ? [...ids, m.id]
                  : [
                      for (final x in ids)
                        if (x != m.id) x,
                    ],
            ),
          ),
        ),
    ];
    return Container(
      padding: EdgeInsets.all(pad),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: Space.md,
        children: [
          Row(
            spacing: Space.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MadarClippedText(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          (mono
                                  ? DashType.monoStrong
                                  : DashType.bodyMedium.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ))
                              .copyWith(color: c.textPrimary),
                    ),
                    Text(
                      restricted
                          ? t(
                              'paymentMethods.availability.selectedCount',
                              count: methods
                                  .where((m) => ids.contains(m.id))
                                  .length,
                            )
                          : t('paymentMethods.availability.inherits'),
                      style: DashType.small.copyWith(color: c.textSecondary),
                    ),
                  ],
                ),
              ),
              // The words are the switch's label: a tap on them toggles too.
              DashPressable(
                key: const ValueKey('allow-restrict'),
                onTap: () => restrict(!restricted),
                isButton: false,
                checked: restricted,
                semanticLabel: t('paymentMethods.availability.restrict'),
                excludeChildSemantics: true,
                pressScale: false,
                builder: (context, s) => Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: Space.sm,
                  children: [
                    Text(
                      t(
                        restricted
                            ? 'paymentMethods.availability.onlySelected'
                            : 'paymentMethods.availability.allMethods',
                      ),
                      style: DashType.body.copyWith(color: c.textSecondary),
                    ),
                    DashSwitch(
                      value: restricted,
                      semanticLabel: t('paymentMethods.availability.restrict'),
                      onChanged: restrict,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (restricted)
            Container(
              padding: const EdgeInsets.only(top: Space.md),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: c.hairline)),
              ),
              child: twoColumns
                  ? _TwoColumns(children: choices)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Space.sm,
                      children: choices,
                    ),
            ),
          if (showEmpty && isEmptyList(value))
            Semantics(
              liveRegion: true,
              child: Text(
                t('paymentMethods.availability.emptyList'),
                style: DashType.small.copyWith(color: c.danger),
              ),
            ),
        ],
      ),
    );
  }
}

/// Two equal columns, filled row by row (`sm:grid-cols-2 gap-2`).
class _TwoColumns extends StatelessWidget {
  const _TwoColumns({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: Space.sm,
    children: [
      for (var i = 0; i < children.length; i += 2)
        Row(
          spacing: Space.sm,
          children: [
            Expanded(child: children[i]),
            Expanded(
              child: i + 1 < children.length
                  ? children[i + 1]
                  : const SizedBox.shrink(),
            ),
          ],
        ),
    ],
  );
}

/// One method to tick: a bordered row, washed while ticked; the whole row
/// toggles.
class _Choice extends StatelessWidget {
  const _Choice({
    required this.name,
    required this.checked,
    required this.onChanged,
    super.key,
  });

  final String name;
  final bool checked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: () => onChanged(!checked),
      isButton: false,
      checked: checked,
      semanticLabel: name,
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) => Container(
        constraints: const BoxConstraints(minHeight: DashMetrics.target),
        padding: const EdgeInsetsDirectional.only(end: Space.md),
        decoration: BoxDecoration(
          color: checked || s.highlighted ? c.muted : null,
          borderRadius: BorderRadius.circular(Radii.sm),
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            DashCheckbox(
              value: checked,
              semanticLabel: name,
              onChanged: (v) => onChanged(v),
            ),
            Expanded(
              child: MadarClippedText(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashType.body.copyWith(color: c.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
