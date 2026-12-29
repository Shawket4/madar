import 'package:rust_bridge/rust_bridge.dart';

/// A key → words lookup (`bridge.tr`, or a widget's own `tr`).
typedef Tr = String Function(String key);

/// Loyalty wording resolved at RENDER from the structured fields the core
/// returns — never the finished words it phrased at lookup time.
///
/// A member, a reward and an award outcome are fetched once and then held in
/// state for as long as the sheet is up. The core phrases their labels in the
/// language in force at the fetch, so a teller who switched language kept
/// reading the old one ("30 points" under an Arabic sheet). Every figure and
/// flag needed is on the view model; only the words are chosen here, from the
/// same keys the core uses (`loyalty::balance_label_key`).

/// "points" / "orders" for a programme's `mode` (`points` | `visits`).
String loyaltyUnit(Tr tr, String mode) =>
    tr(mode == 'visits' ? 'loyalty.unit_orders' : 'loyalty.unit_points');

/// "30 / 100", or the earned line once the card reaches a reward.
String loyaltyProgress(Tr tr, LoyaltyMemberView m) =>
    m.nextRewardCost > 0 && m.balance >= m.nextRewardCost
    ? tr('loyalty.reward_earned')
    : '${m.balance} / ${m.nextRewardCost}';

/// "5 orders" — what one reward costs.
String loyaltyCost(Tr tr, LoyaltyRewardView r) =>
    '${r.costAmount} ${loyaltyUnit(tr, r.costCurrency)}';

/// Nothing went on the card. `pointsAwarded` is the first track's share only;
/// the sale may have earned on another.
bool loyaltyNothingEarned(LoyaltyAwardOutcome o) =>
    o.pointsAwarded == 0 && o.tracks.every((t) => t.awarded == 0);

/// The award sheet's headline: added, already collected, nothing, or queued.
String loyaltyAwardHeadline(Tr tr, LoyaltyAwardOutcome o) => tr(switch (o) {
  LoyaltyAwardOutcome(queued: true) => 'loyalty.points_queued',
  LoyaltyAwardOutcome(alreadyCollected: true) => 'loyalty.already_collected',
  _ when loyaltyNothingEarned(o) => 'loyalty.no_points',
  _ => 'loyalty.points_added',
});

/// The line under it: where the customer now stands, or why there is no
/// balance to show. A queued press has no member: the core wrote its line,
/// naming the customer when the till's own list knows them.
String loyaltyAwardDetail(Tr tr, LoyaltyAwardOutcome o) => switch (o.member) {
  null => o.detail.trim().isEmpty ? tr('loyalty.queued_hint') : o.detail,
  final m => [
    '${m.name} — ${m.balance} ${loyaltyUnit(tr, m.mode)} · ${loyaltyProgress(tr, m)}',
    // A card with several tracks: one line per other track that it has.
    for (final t in o.tracks)
      if (t.position > 1)
        '${t.name} +${t.awarded} · ${loyaltyTrackProgress(tr, t.balance, t.size)}',
  ].join('\n'),
};

/// A track's "3 / 6", or the earned line once it holds a reward.
String loyaltyTrackProgress(Tr tr, int balance, int size) =>
    size > 0 && balance >= size
    ? tr('loyalty.reward_earned')
    : '$balance / $size';
