/// What [DashPickBranch] offers on a staff page: the branches the top bar
/// offers, and a pick that sets the top bar's branch.
library;

import 'package:dashboard_core/dashboard_core.dart';
import 'package:dashboard_core/shell.dart';
import 'package:dashboard_kit/dashboard_kit.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'attendance_errors.dart';

DashBranchChoices staffBranchChoices(WidgetRef ref) {
  final q = ref.watch(branchesProvider);
  return DashBranchChoices(
    branches: [
      for (final b in ref.watch(activeBranchesProvider) ?? const [])
        DashBranch(id: b.id, name: b.name),
    ],
    loading: q.awaitingFirst,
    errorMessage: q.failedFirst
        ? attendanceErrorText(
            q.error,
            ref.watch(tProvider),
            ref.watch(formatProvider),
          )
        : null,
    retrying: q.isLoading,
    onRetry: () => ref.invalidate(branchesProvider),
    onPick: ref.pickBranch,
  );
}
