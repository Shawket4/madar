/// Rewards › Overview's reads, over the top bar's branch and dates.
library;

import 'package:dashboard_api/dashboard_api.dart';
import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show FutureProviderFamily;

import 'rewards_data.dart';

typedef RewardsRange = ({String? branchId, String from, String to});

extension RewardsScope on Scope {
  RewardsRange get rewardsRange => (branchId: branchId, from: from, to: to);
}

FutureProviderFamily<T, RewardsRange> _over<T>(
  String path,
  Future<T> Function(LoyaltyApi api, String? branch, DateTime a, DateTime b)
  read,
) => FutureProvider.autoDispose.family<T, RewardsRange>((ref, k) {
  ref.webCache();
  ref.watch(realtimeEpochProvider(path));
  return read(
    ref.watch(apiProvider).loyalty,
    k.branchId,
    DateTime.parse(k.from),
    DateTime.parse(k.to),
  );
});

/// Who is on the card and who comes back.
final behaviorProvider = _over<LoyaltyBehavior>(
  '/loyalty/behavior',
  (api, branch, a, b) =>
      api.getLoyaltyBehavior(branchId: branch, from: a, to: b),
);

/// The books: what was given and what is owed (needs `loyalty.read` too).
final analyticsProvider = _over<LoyaltyAnalytics>(
  LoyaltyPaths.analytics,
  (api, branch, a, b) =>
      api.getLoyaltyAnalytics(branchId: branch, from: a, to: b),
);

/// Day by day, each stamp track, the wallets and the messages.
final statsProvider = _over<RewardsStats>(
  '/loyalty/stats',
  (api, branch, a, b) => api.getLoyaltyStats(branchId: branch, from: a, to: b),
);

/// Birthdays and win-back: who came back within 30 days.
final campaignsProvider = _over<CampaignEffectiveness>(
  '/loyalty/campaign-effectiveness',
  (api, branch, a, b) =>
      api.getLoyaltyCampaignEffectiveness(branchId: branch, from: a, to: b),
);

/// Week by week, what members were given and didn't spend.
final owedProvider = _over<LiabilityTrend>(
  '/loyalty/liability-trend',
  (api, branch, a, b) =>
      api.getLoyaltyLiabilityTrend(branchId: branch, from: a, to: b),
);

/// The latest messages sent on the card.
final recentMessagesProvider = FutureProvider.autoDispose<BroadcastsPage>((
  ref,
) {
  ref.webCache();
  ref.watch(realtimeEpochProvider('/loyalty/broadcasts'));
  return ref.watch(apiProvider).loyalty.listLoyaltyBroadcasts(limit: 3);
});
