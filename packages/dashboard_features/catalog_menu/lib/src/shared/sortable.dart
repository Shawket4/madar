/// A list put in order by hand (the web's `features/menu/sortable.tsx`): a
/// handle to drag by, arrows on a wide screen, "Move up" and "Move down" in the
/// row's ⋮ menu on a phone, where there is no room for arrows.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

/// [children] (each with a key) in an order the person changes by dragging.
class MenuSortableList extends StatelessWidget {
  const MenuSortableList({
    required this.onMove,
    required this.children,
    super.key,
  });

  /// From one index to another.
  final void Function(int from, int to) onMove;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ReorderableListView(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    buildDefaultDragHandles: false,
    proxyDecorator: (child, _, _) => Material(
      type: MaterialType.transparency,
      child: Opacity(opacity: 0.7, child: child),
    ),
    onReorderItem: (from, to) {
      if (to != from) onMove(from, to);
    },
    children: [
      for (final w in children)
        Padding(
          key: ValueKey(('sortable', w.key)),
          padding: const EdgeInsets.only(bottom: Space.sm),
          child: w,
        ),
    ],
  );
}

/// Where a row stands in its list, and how it moves.
class MenuSortable {
  const MenuSortable({
    required this.index,
    required this.count,
    required this.onMove,
    this.busy = false,
  });

  final int index;
  final int count;
  final void Function(int from, int to) onMove;
  final bool busy;
}

/// One row: the handle, [leading], the [body], [trailing], then the ⋮ menu.
/// Without [sortable] it has no handle and no arrows. On a phone [trailing]
/// goes under the body when [wrapTrailing].
class MenuSortableRow extends StatelessWidget {
  const MenuSortableRow({
    required this.name,
    required this.body,
    this.sortable,
    this.leading,
    this.trailing,
    this.wrapTrailing = false,
    this.acts = const [],
    this.onOpen,
    this.onIntent,
    this.below,
    super.key,
  });

  /// What the handle and the menu name.
  final String name;
  final MenuSortable? sortable;
  final Widget? leading;
  final Widget body;
  final Widget? trailing;
  final bool wrapTrailing;
  final List<DashAct> acts;

  /// A tap on the row itself.
  final VoidCallback? onOpen;

  /// Pointing at the row: warm what [onOpen] reads.
  final VoidCallback? onIntent;

  /// Under the row, across it: what belongs to it. Not part of [onOpen]'s tap.
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final t = context.translator;
    final phone = DashBreakpoints.isPhone(context);
    final s = sortable;
    final up = s == null || s.busy || s.index == 0
        ? null
        : () => s.onMove(s.index, s.index - 1);
    final down = s == null || s.busy || s.index == s.count - 1
        ? null
        : () => s.onMove(s.index, s.index + 1);
    final under = phone && wrapTrailing ? trailing : null;
    final line = Row(
      spacing: phone ? Space.sm : Space.md,
      children: [
        if (s != null) MenuDragHandle(index: s.index, name: name),
        ?leading,
        Expanded(child: body),
        if (under == null) ?trailing,
        if (s != null && !phone)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              DashIconButton(
                icon: 'arrow-up',
                semanticLabel: t('menu.studio.steps.moveUp'),
                onPressed: up,
              ),
              DashIconButton(
                icon: 'arrow-down',
                semanticLabel: t('menu.studio.steps.moveDown'),
                onPressed: down,
              ),
            ],
          ),
        DashRowMenu(
          name: name,
          acts: [
            if (s != null && phone) ...[
              if (up != null)
                DashAct(
                  label: t('menu.studio.steps.moveUp'),
                  icon: 'arrow-up',
                  run: up,
                ),
              if (down != null)
                DashAct(
                  label: t('menu.studio.steps.moveDown'),
                  icon: 'arrow-down',
                  run: down,
                ),
            ],
            ...acts,
          ],
        ),
      ],
    );
    final content = under == null
        ? line
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            spacing: Space.sm,
            children: [
              line,
              Align(alignment: AlignmentDirectional.centerEnd, child: under),
            ],
          );
    const pad = EdgeInsets.all(Space.sm + DashMetrics.hair);
    final row = onOpen == null
        ? Padding(padding: pad, child: content)
        : DashPressable(
            onTap: onOpen,
            onIntent: onIntent,
            semanticLabel: name,
            pressScale: false,
            builder: (context, st) => Container(
              padding: pad,
              decoration: BoxDecoration(
                color: st.hovered ? c.hover : null,
                borderRadius: BorderRadius.circular(Radii.control),
              ),
              child: content,
            ),
          );
    return Container(
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: below == null
          ? row
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                row,
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: Space.lg,
                    vertical: Space.xs,
                  ),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: c.hairline)),
                  ),
                  child: below,
                ),
              ],
            ),
    );
  }
}

/// The handle a row is dragged by.
class MenuDragHandle extends StatelessWidget {
  const MenuDragHandle({required this.index, required this.name, super.key});

  final int index;
  final String name;

  @override
  Widget build(BuildContext context) => ReorderableDragStartListener(
    index: index,
    child: Semantics(
      container: true,
      button: true,
      label: context.t('menu.combined.dragToReorder', args: {'name': name}),
      child: SizedBox.square(
        dimension: DashMetrics.target,
        child: Center(
          child: DashIcon(
            'grip-vertical',
            size: IconSize.sm,
            color: context.madarColors.textMuted,
          ),
        ),
      ),
    ),
  );
}
