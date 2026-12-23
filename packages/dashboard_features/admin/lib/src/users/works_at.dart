/// Where a person works (web `features/users/works-at.ts`,
/// `works-at-field.tsx`): every branch, or the ones ticked.
library;

import 'package:dashboard_api/dashboard_api.dart' show Branch, UserRole;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'users_data.dart' show defaultBranchIdsFor;

/// With no place named, these work NOWHERE; any other role works everywhere
/// (the server's `empty_list_means_everywhere`).
const List<UserRole> _namedPlacesOnly = [
  UserRole.branchManager,
  UserRole.production,
];

/// What the Add person form asks about where they work. `everywhere`: "All
/// branches" is a choice. Never for someone who runs only some branches
/// themselves: the server answers `BRANCHES_REQUIRED`.
({bool ask, bool everywhere}) worksAtRule(
  UserRole role, {
  required bool creatorEverywhere,
}) => switch (role) {
  UserRole.orgAdmin || UserRole.superAdmin => (ask: false, everywhere: true),
  _ => (
    ask: true,
    everywhere: creatorEverywhere && !_namedPlacesOnly.contains(role),
  ),
};

/// What is ticked to begin with: the factories for production, else the only
/// place there is.
List<String> startingPlaces(UserRole role, List<Branch> places) =>
    role == UserRole.production
    ? defaultBranchIdsFor(role.toJson(), places)
    : places.length == 1
    ? [places.single.id]
    : const [];

/// The "Works at" field.
class WorksAtField extends ConsumerWidget {
  const WorksAtField({
    required this.places,
    required this.onRetry,
    required this.everywhere,
    required this.all,
    required this.onAll,
    required this.value,
    required this.onChanged,
    this.enabled = true,
    this.errorText,
    super.key,
  });

  /// The active places of the org the signed-in person may read.
  final AsyncValue<List<Branch>> places;
  final VoidCallback onRetry;

  /// Whether "All branches" may be chosen ([worksAtRule]).
  final bool everywhere;
  final bool all;
  final ValueChanged<bool> onAll;
  final List<String> value;
  final ValueChanged<List<String>> onChanged;
  final bool enabled;

  /// The page's own word on it; else the field checks itself in its form.
  final String? errorText;

  /// The list scrolls past this height (four rows and a half, so a fifth
  /// shows there is more): many branches keep the form in reach.
  static const double _maxHeight = 198;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final everyBranch = everywhere && all;
    return DashFormField<String>(
      label: t('users.worksAt'),
      errorText: errorText,
      // One text for the choice: the check runs again when it changes.
      value: everyBranch ? 'all' : value.join(','),
      validator: (v) => v.isEmpty ? t('users.worksAtRequired') : null,
      builder: (context, invalid) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.sm,
        children: [
          if (everywhere)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashSegmentedControl<bool>(
                key: const ValueKey('works-at-all'),
                semanticLabel: t('users.worksAt'),
                value: all,
                enabled: enabled,
                onChanged: onAll,
                options: [
                  DashOption(value: true, label: t('access.allBranches')),
                  DashOption(value: false, label: t('users.worksAtSome')),
                ],
              ),
            ),
          if (!everyBranch) _list(context, t, invalid),
        ],
      ),
    );
  }

  Widget _list(BuildContext context, Translator t, bool invalid) {
    final c = context.madarColors;
    final list = places.value;
    if (list == null) {
      if (!places.hasError) return const DashSkeleton(height: Space.xxl);
      return Row(
        spacing: Space.sm,
        children: [
          Expanded(
            child: Text(
              t('users.worksAtFailed'),
              style: DashType.body.copyWith(color: c.textSecondary),
            ),
          ),
          DashButton(
            key: const ValueKey('works-at-retry'),
            label: t('common.retry'),
            variant: DashButtonVariant.outline,
            size: DashButtonSize.compact,
            onPressed: onRetry,
          ),
        ],
      );
    }
    return Container(
      constraints: const BoxConstraints(maxHeight: _maxHeight),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: invalid ? c.danger : c.hairline),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: Space.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final p in list)
              DashCheckboxField(
                key: ValueKey('works-at-${p.id}'),
                label: p.name,
                value: value.contains(p.id),
                enabled: enabled,
                onChanged: (on) => onChanged([
                  for (final id in value)
                    if (id != p.id) id,
                  if (on) p.id,
                ]),
              ),
          ],
        ),
      ),
    );
  }
}
