import 'package:design_system/design_system.dart';
import 'package:flutter/widgets.dart';

import '../buttons.dart';
import '../foundation/l10n.dart';
import '../foundation/popover.dart';
import '../foundation/tokens.dart';
import 'host.dart';

/// One act of a ⋮ menu: something to do ([run]) or a page to open ([link]).
/// Leave out what the person may not do: `[if (can) DashAct(...)]`.
@immutable
class DashAct {
  const DashAct({
    required this.label,
    this.icon,
    this.run,
    this.link,
    this.danger = false,
    this.blockedBecause,
    this.enabled = true,
    this.onIntent,
  }) : assert(
         (run == null) != (link == null) || blockedBecause != null || !enabled,
         'an act runs something or opens a page',
       );

  final String label;

  /// A `MadarIcon` name.
  final String? icon;
  final VoidCallback? run;

  /// A location in the app, opened by the shell and warmed before the press.
  final String? link;

  /// Deletes, cancels or revokes: red, and always after the rest.
  final bool danger;

  /// Why it can't be done to this one. The act stays listed and readable,
  /// but does nothing.
  final String? blockedBecause;
  final bool enabled;

  /// About to be chosen: warm the read [run] opens.
  final VoidCallback? onIntent;
}

/// [acts] as a menu's items: the red ones last, after a line.
List<DashMenuItem> _items(BuildContext context, List<DashAct> acts) {
  DashMenuItem item(DashAct a) {
    final blocked = a.blockedBecause != null;
    return DashMenuItem(
      label: a.label,
      icon: a.icon,
      enabled: a.enabled && !blocked,
      destructive: a.danger && !blocked,
      description: a.blockedBecause,
      onIntent: a.onIntent,
      to: a.link,
      onSelected: a.link == null
          ? a.run
          : () => DashKitHost.open(context, a.link!),
    );
  }

  final safe = [
    for (final a in acts)
      if (!a.danger) a,
  ];
  final danger = [
    for (final a in acts)
      if (a.danger) a,
  ];
  return [
    ...safe.map(item),
    if (safe.isNotEmpty && danger.isNotEmpty) const DashMenuItem.divider(),
    ...danger.map(item),
  ];
}

/// The ⋮ menu of one row of a list: every act but the row's own tap. With
/// nothing the person may do there is no menu. Its taps never open the row.
class DashRowMenu extends StatelessWidget {
  const DashRowMenu({
    required this.name,
    required this.acts,
    this.busy = false,
    super.key,
  });

  /// Whose acts they are ("Zamalek"): the button's name for a screen reader.
  final String name;
  final List<DashAct> acts;

  /// One of them is running.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (acts.isEmpty) return const SizedBox.shrink();
    return DashMenu(
      width: _menuWidth(acts),
      items: _items(context, acts),
      builder: (context, menu) => DashIconButton(
        icon: 'more-vertical',
        semanticLabel: context.dashStrings.actionsFor(name),
        loading: busy,
        color: context.madarColors.textSecondary,
        onPressed: menu.toggle,
      ),
    );
  }
}

/// The ⋮ menu of a page (`more` of a list page and of a record page): its
/// rare acts. The same rules as a row's.
class DashPageMenu extends StatelessWidget {
  const DashPageMenu({required this.acts, this.busy = false, super.key});

  final List<DashAct> acts;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (acts.isEmpty) return const SizedBox.shrink();
    return DashMenu(
      width: _menuWidth(acts),
      items: _items(context, acts),
      builder: (context, menu) => DashIconButton(
        icon: 'more-vertical',
        semanticLabel: context.dashStrings.moreActions,
        variant: DashButtonVariant.outline,
        loading: busy,
        onPressed: menu.toggle,
      ),
    );
  }
}

/// A reason needs a line it can be read on.
double _menuWidth(List<DashAct> acts) =>
    acts.any((a) => a.blockedBecause != null)
    ? DashMetrics.popover
    : DashMetrics.menu;
