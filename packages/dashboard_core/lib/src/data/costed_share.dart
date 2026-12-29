/// How much of the item sales has a known cost (the web's `costedShare`,
/// `features/insights/costed-share.ts`): the margin is only about that part,
/// and with none of it there is no margin to show.
library;

import 'package:dashboard_api/dashboard_api.dart' show LedgerTotals;

enum CostedShare { all, some, none }

CostedShare costedShareOf(LedgerTotals? t) =>
    t == null || t.revenueCostUnknown <= 0
    ? CostedShare.all
    : t.revenueCostUnknown >= t.revenue
    ? CostedShare.none
    : CostedShare.some;
