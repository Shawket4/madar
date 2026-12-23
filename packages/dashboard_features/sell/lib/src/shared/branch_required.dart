/// The branch a one-branch page (Floor, Bookings, Orders › In progress) is
/// about. With "All branches" there is none: the page asks which
/// (`DashPickBranch`) and makes no read.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The selected branch, or null while All branches is selected.
final sellBranchIdProvider = Provider<String?>(
  (ref) => ref.watch(currentScopeProvider.select((s) => s.branchId)),
);
