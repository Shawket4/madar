/// Pricing & availability › Named stops (the web's `branch-dose-stops.tsx`): a
/// branch's own named stops on each dose dial, over the organisation's, held as
/// drafts for the page's one Save. A drink with its own list keeps it at this
/// branch too; the card says how many do.
library;

import 'package:dashboard_api/dashboard_api.dart' show BranchDoseStops;
import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:design_system/design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../dose/dose_badge.dart';
import '../dose/dose_model.dart';
import '../dose/dose_stops_editor.dart';
import '../dose/dose_stops_level.dart';
import 'pricing_providers.dart';

/// What was typed on each dose, by its choice id.
typedef BranchStopDrafts = Map<String, StopsDraft>;

StoredStops branchStoredStops(BranchDoseStops g) =>
    (stops: g.stops, own: g.stopsSource == StopsLevel.branch.source);

/// The doses whose stops differ from what the server holds.
List<BranchDoseStops> changedBranchStops(
  List<BranchDoseStops> groups,
  BranchStopDrafts drafts,
) => [
  for (final g in groups)
    if (stopsChanged(drafts[g.groupId], branchStoredStops(g), g.rule)) g,
];

/// The first changed dose whose stops do not hold, or null.
String? badBranchStops(
  List<BranchDoseStops> changed,
  BranchStopDrafts drafts,
  Translator t,
  AmountText fmt,
) {
  for (final g in changed) {
    final messages = stopMessages(t, fmt, dialOf(g.rule));
    if (!stopsHold(drafts[g.groupId], g.rule, messages)) return g.groupName;
  }
  return null;
}

class BranchDoseStopsPanel extends ConsumerWidget {
  const BranchDoseStopsPanel({
    required this.branchId,
    required this.drafts,
    required this.onDraft,
    required this.showIssues,
    super.key,
  });

  final String branchId;
  final BranchStopDrafts drafts;
  final void Function(String groupId, StopsDraft? draft) onDraft;

  /// A save was tried.
  final bool showIssues;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(tProvider);
    final c = context.madarColors;
    final provider = branchDoseStopsProvider(branchId);
    final q = ref.watch(provider);
    final canEdit = ref.watch(
      authzProvider.select((a) => a.can(Cap.menuItemsEdit)),
    );
    if (q.failedFirst) {
      return DashErrorState(
        message: errorMessage(q.error, t),
        onRetry: () => ref.invalidate(provider),
        retrying: q.isLoading,
      );
    }
    final groups = q.value;
    if (groups == null) {
      return const DashSkeleton(height: Space.xxl * 6, radius: Radii.card);
    }
    if (groups.isEmpty) {
      return DashEmptyState(icon: 'gauge', title: t('menu.dose.stops.none'));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: Space.md,
      children: [
        for (final g in groups)
          DashCard(
            key: ValueKey('branch-dose-${g.groupId}'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              spacing: Space.md,
              children: [
                Wrap(
                  spacing: Space.sm,
                  runSpacing: Space.xs,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      g.groupName,
                      style: DashType.bodyStrong.copyWith(color: c.textPrimary),
                    ),
                    DoseBadge(g.rule),
                  ],
                ),
                StopsOverride(
                  level: StopsLevel.branch,
                  id: g.groupId,
                  rule: g.rule,
                  stored: branchStoredStops(g),
                  source: g.stopsSource,
                  draft: drafts[g.groupId],
                  onDraft: (d) => onDraft(g.groupId, d),
                  showIssues: showIssues,
                  readOnly: !canEdit,
                  note: g.drinksWithOwn > 0
                      ? t(
                          'menu.dose.stops.drinksWithOwn',
                          count: g.drinksWithOwn,
                        )
                      : null,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
