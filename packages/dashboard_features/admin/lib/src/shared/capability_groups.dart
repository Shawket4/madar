/// Every shown capability, grouped with plain names (the web's
/// `features/access/capability-groups.tsx`), shared by the person access
/// sheet (ADM-USR-045/046) and the Roles & Permissions page (ADM-ROL-013/014).
/// [CapabilityGroupsList.control] draws the end side of a row (a switch, the
/// three-way control, "Always on"); each group's advanced tier sits behind
/// one collapsed "Advanced (N)" section.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'capability_catalog.dart';
import 'permission_search.dart';

/// The "Always on" marker of a core capability: locked, never a toggle.
class AlwaysOnBadge extends ConsumerWidget {
  const AlwaysOnBadge({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.madarColors;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: Space.sm,
        vertical: Space.xs / 2,
      ),
      decoration: BoxDecoration(
        color: c.muted,
        borderRadius: BorderRadius.circular(Radii.xs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: Space.xs,
        children: [
          DashIcon('lock', size: IconSize.xs, color: c.textSecondary),
          Text(
            ref.t('access.alwaysOn'),
            style: DashType.smallMedium.copyWith(color: c.textSecondary),
          ),
        ],
      ),
    );
  }
}

class CapabilityGroupsList extends ConsumerStatefulWidget {
  const CapabilityGroupsList({
    required this.control,
    this.filter,
    this.stacked = false,
    super.key,
  });

  /// The end side of [meta]'s row.
  final Widget Function(BuildContext context, CapabilityMeta meta) control;

  /// Which capabilities to show (all non-legacy when null).
  final bool Function(CapabilityMeta meta)? filter;

  /// The control under the words instead of beside them (a wide control on
  /// a phone, where the web's row would squeeze the words to a sliver).
  final bool stacked;

  @override
  ConsumerState<CapabilityGroupsList> createState() =>
      _CapabilityGroupsListState();
}

class _CapabilityGroupsListState extends ConsumerState<CapabilityGroupsList> {
  bool _showAdvanced = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final lang = ref.watch(localeProvider);
    final filter = widget.filter;
    final words = searchWords(_query);
    final searching = words.isNotEmpty;
    final groups = [
      for (final g in catalogGroups())
        if (filter == null) g else g.where(filter),
    ].where((g) => !g.isEmpty).toList();
    final shown = [
      for (final g in groups)
        if (searching)
          g.where(
            (m) => capabilityMatches(m, words, groupEn: g.en, groupAr: g.ar),
          )
        else
          g,
    ].where((g) => !g.isEmpty).toList();
    final advancedCount = shown.fold<int>(0, (n, g) => n + g.advanced.length);
    final matchCount =
        shown.fold<int>(0, (n, g) => n + g.main.length) + advancedCount;
    final open = searching || _showAdvanced;

    Widget section(CatalogGroup g, List<CapabilityMeta> caps) => _GroupCard(
      title: g.label(lang),
      children: [
        for (final meta in caps)
          _CapabilityRow(
            label: meta.label(lang),
            hint: meta.hint(lang),
            control: widget.control(context, meta),
            stacked: widget.stacked,
          ),
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Space.lg,
      children: [
        if (groups.isNotEmpty)
          PermissionSearchField(
            value: _query,
            onChanged: (v) => setState(() => _query = v),
          ),
        if (searching && shown.isNotEmpty)
          Text(
            ref.t('access.searchCount', count: matchCount),
            key: const ValueKey('permission-search-count'),
            style: DashType.small.copyWith(
              color: context.madarColors.textSecondary,
            ),
          ),
        if (searching && shown.isEmpty)
          DashEmptyState(
            key: const ValueKey('permission-search-empty'),
            icon: 'search',
            title: ref.t('access.searchEmpty', args: {'query': _query}),
          ),
        for (final g in shown)
          if (g.main.isNotEmpty) section(g, g.main),
        if (advancedCount > 0)
          _AdvancedToggle(
            label: ref.t('access.advanced'),
            count: advancedCount,
            open: open,
            // While searching, Advanced is held open.
            onTap: searching
                ? () {}
                : () => setState(() => _showAdvanced = !_showAdvanced),
          ),
        if (advancedCount > 0 && open)
          for (final g in shown)
            if (g.advanced.isNotEmpty) section(g, g.advanced),
      ],
    );
  }
}

/// The search box over a permission list (placeholder "Search permissions",
/// × to clear, Esc clears on a keyboard).
class PermissionSearchField extends ConsumerWidget {
  const PermissionSearchField({
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) => DashSearchInput(
    key: const ValueKey('permission-search'),
    value: value,
    onChanged: onChanged,
    placeholder: ref.t('access.searchPlaceholder'),
  );
}

class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: c.muted,
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.md,
            ),
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: DashType.bodyStrong.copyWith(color: c.textPrimary),
              ),
            ),
          ),
          for (final (i, row) in children.indexed) ...[
            if (i > 0) const MadarHairline(light: true),
            row,
          ],
        ],
      ),
    );
  }
}

class _CapabilityRow extends StatelessWidget {
  const _CapabilityRow({
    required this.label,
    required this.hint,
    required this.control,
    this.stacked = false,
  });

  final String label;
  final String? hint;
  final Widget control;
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: DashType.bodyMedium.copyWith(color: c.textPrimary)),
        if (hint != null && hint!.isNotEmpty)
          Text(hint!, style: DashType.small.copyWith(color: c.textSecondary)),
      ],
    );
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: DashMetrics.listRow),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.sm,
        ),
        child: stacked
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Space.sm,
                children: [
                  words,
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: control,
                  ),
                ],
              )
            : Row(
                spacing: Space.lg,
                children: [
                  Expanded(child: words),
                  control,
                ],
              ),
      ),
    );
  }
}

class _AdvancedToggle extends StatelessWidget {
  const _AdvancedToggle({
    required this.label,
    required this.count,
    required this.open,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.madarColors;
    return DashPressable(
      onTap: onTap,
      semanticLabel: '$label ($count)',
      excludeChildSemantics: true,
      pressScale: false,
      builder: (context, s) => Container(
        constraints: const BoxConstraints(minHeight: DashMetrics.target),
        padding: const EdgeInsets.symmetric(
          horizontal: Space.lg,
          vertical: Space.md,
        ),
        decoration: BoxDecoration(
          color: s.highlighted ? c.hover : c.card,
          borderRadius: BorderRadius.circular(Radii.control),
          border: Border.all(color: c.hairline),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '$label '),
                    TextSpan(
                      text: '($count)',
                      style: DashType.body.copyWith(color: c.textSecondary),
                    ),
                  ],
                ),
                style: DashType.bodyStrong.copyWith(color: c.textPrimary),
              ),
            ),
            AnimatedRotation(
              turns: open ? 0.5 : 0,
              duration: DashMotion.of(context, DashMotion.base),
              child: DashIcon(
                'chevron-down',
                size: IconSize.sm,
                color: c.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
