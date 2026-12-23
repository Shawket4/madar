/// The Refresh button of every staff page (`dawam/refresh-button.tsx`,
/// TEAM-ALL-008; the kit draws it and it spins while the page's reads are in
/// flight): it asks the server again for what the page shows under `/staff`
/// (segment bounded). Pulling the page down does the same.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'staff_query.dart';

VoidCallback staffRefresh(
  WidgetRef ref, {
  List<String> prefixes = const [dawamKeyPrefix],

  /// Reads the staff revisions do not reach (Set-up's branches).
  VoidCallback? also,
}) => () {
  ref.read(staffRevisionsProvider.notifier).refetch(prefixes);
  also?.call();
};
