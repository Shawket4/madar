// TEMPORARY until rebuild/flutter-kit lands: the names of KIT-FLUTTER.md over
// what the kit has today. Deleted on merge.
import 'package:dashboard_kit/dashboard_kit.dart' as k;
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';

class DashTab {
  const DashTab({required this.value, required this.label, this.hidden = false});
  final String value;
  final String label;
  final bool hidden;
}

class DashPickBranch extends StatelessWidget {
  const DashPickBranch({required this.title, this.hint, super.key});
  final String title;
  final String? hint;
  @override
  Widget build(BuildContext context) =>
      k.DashEmptyState(icon: 'store', title: title, description: hint);
}

class DashTabs {
  const DashTabs({required this.value, required this.onChange, required this.items});
  final String value;
  final ValueChanged<String> onChange;
  final List<DashTab> items;
}

class DashSearch {
  const DashSearch({required this.value, required this.onChange, this.placeholder});
  final String value;
  final ValueChanged<String> onChange;
  final String? placeholder;
}

class DashAct {
  const DashAct({
    required this.label,
    this.icon,
    this.run,
    this.link,
    this.danger = false,
    this.blockedBecause,
  });
  final String label;
  final String? icon;
  final VoidCallback? run;
  final String? link;
  final bool danger;
  final String? blockedBecause;
}

class DashPageScope extends StatelessWidget {
  const DashPageScope({required this.branch, required this.dates, required this.child, super.key});
  final bool branch;
  final bool dates;
  final Widget child;
  @override
  Widget build(BuildContext context) => child;
}

class DashListPage extends StatelessWidget {
  const DashListPage({
    required this.title,
    required this.child,
    this.description,
    this.primary,
    this.exportButton,
    this.more,
    this.tabs,
    this.search,
    this.filters,
    this.figures,
    super.key,
  });
  final String title;
  final String? description;
  final Widget? primary;
  final Widget? exportButton;
  final List<DashAct>? more;
  final DashTabs? tabs;
  final DashSearch? search;
  final List<Widget>? filters;
  final Widget? figures;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final i in tabs?.items ?? const <DashTab>[])
        if (!i.hidden) i,
    ];
    return k.DashPageScaffold(
      title: title,
      subtitle: description,
      actions: [
        ?exportButton,
        ?primary,
        if (more?.isNotEmpty ?? false) DashRowMenu(name: title, acts: more!),
      ],
      tabs: shown.length < 2
          ? null
          : k.DashPageTabs<String>(
              tabs: [
                for (final i in shown) k.DashTab(value: i.value, label: i.label),
              ],
              value: tabs!.value,
              onChanged: tabs!.onChange,
            ),
      filters: search == null && (filters?.isEmpty ?? true)
          ? null
          : k.DashFilterBar(
              searchValue: search?.value,
              onSearchChanged: search?.onChange,
              searchPlaceholder: search?.placeholder,
              filters: filters ?? const [],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.lg,
        children: [?figures, child],
      ),
    );
  }
}

class DashRowMenu extends StatelessWidget {
  const DashRowMenu({required this.name, required this.acts, super.key});
  final String name;
  final List<DashAct> acts;
  @override
  Widget build(BuildContext context) => acts.isEmpty
      ? const SizedBox.shrink()
      : k.DashPopover(
          width: 240,
          anchor: (context, ctl) => k.DashIconButton(
            icon: 'ellipsis-vertical',
            semanticLabel: 'Actions for $name',
            onPressed: ctl.toggle,
          ),
          content: (context, ctl) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final a in acts)
                k.DashButton(
                  label: a.label,
                  icon: a.icon,
                  variant: k.DashButtonVariant.ghost,
                  onPressed: () {
                    ctl.close();
                    a.run?.call();
                  },
                ),
            ],
          ),
        );
}
