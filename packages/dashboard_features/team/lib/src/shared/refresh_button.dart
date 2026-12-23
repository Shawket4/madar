/// Refresh, in every staff page's ⋮ (`dawam/refresh-button.tsx`,
/// TEAM-ALL-008): it asks the server again for what the page shows under
/// `/staff` (segment bounded). Pulling the page down does the same.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'staff_query.dart';

DashAct staffRefreshAct(
  WidgetRef ref,
  Translator t, {
  List<String> prefixes = const [dawamKeyPrefix],

  /// Reads the staff revisions do not reach (Set-up's branches).
  void Function()? also,
}) => DashAct(
  label: t('common.refresh'),
  icon: 'refresh-cw',
  run: () {
    ref.read(staffRevisionsProvider.notifier).refetch(prefixes);
    also?.call();
  },
);
