/// The pricing page's "Named stops" section (the web's branch override on
/// `pricing-availability-page.tsx`): for the branch in the top bar, each
/// dose group's named stops as this branch's dials show them, where they
/// come from, and the branch's own list ("Reset to the organisation's"
/// drops it). A drink with its own list keeps it here too; the section says
/// how many do. Nothing shows for an org with no dose group, nor on a server
/// from before named stops (review S1: this dashboard may ship before its
/// backend): its 404 is silent, no error and no Retry.
library;

import 'package:dashboard_api/dashboard_api.dart' show ApiException;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../groups/dose_stops_level.dart';
import 'pricing_providers.dart';

class BranchDoseStopsSection extends ConsumerWidget {
  const BranchDoseStopsSection({required this.branchId, super.key});

  final String branchId;

  static const Key sectionKey = ValueKey('branch-dose-stops');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final q = ref.watch(branchDoseStopsProvider(branchId));
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.menuItemsEdit)),
    );
    final groups = q.value;
    // A server from before named stops has no such route: nothing to say.
    if (q.error case ApiException(status: 404)) return const SizedBox.shrink();
    // A secondary section: it waits quietly, and an org with no dose group
    // never sees it.
    if (groups == null && !(q.hasError && !q.retrying)) {
      return const SizedBox.shrink();
    }
    if (groups != null && groups.isEmpty) return const SizedBox.shrink();

    return Container(
      key: sectionKey,
      margin: const EdgeInsets.only(bottom: Space.lg),
      padding: const EdgeInsets.all(Space.md),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.card),
        border: Border.all(color: c.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Space.md,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: DashMetrics.hair,
            children: [
              Text(
                t('menu.dose.stops.title'),
                style: DashType.bodyMedium.copyWith(color: c.textPrimary),
              ),
              Text(
                t('menu.dose.stops.branchHelp'),
                style: DashType.small.copyWith(color: c.textSecondary),
              ),
            ],
          ),
          if (groups == null)
            Wrap(
              spacing: Space.sm,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  errorMessage(q.error, t),
                  style: DashType.small.copyWith(color: c.danger),
                ),
                DashButton(
                  label: t('common.retry'),
                  variant: DashButtonVariant.link,
                  size: DashButtonSize.compact,
                  loading: q.isLoading,
                  onPressed: () =>
                      ref.invalidate(branchDoseStopsProvider(branchId)),
                ),
              ],
            )
          else
            for (final (i, g) in groups.indexed)
              Container(
                padding: EdgeInsets.only(top: i == 0 ? 0 : Space.md),
                decoration: i == 0
                    ? null
                    : BoxDecoration(
                        border: Border(top: BorderSide(color: c.hairline)),
                      ),
                child: LevelStopsPanel(
                  level: StopsLevel.branch,
                  ownerId: branchId,
                  groupId: g.groupId,
                  rule: g.rule,
                  stops: g.stops,
                  source: g.stopsSource,
                  readOnly: !canEdit,
                  title: g.groupName,
                  note: g.drinksWithOwn > 0
                      ? t(
                          'menu.dose.stops.drinksWithOwn',
                          count: g.drinksWithOwn,
                        )
                      : null,
                ),
              ),
        ],
      ),
    );
  }
}
